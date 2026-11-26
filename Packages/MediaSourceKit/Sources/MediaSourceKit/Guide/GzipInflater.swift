import Compression
import Foundation

/// Undoes gzip (RFC 1952) a piece at a time, so a guide file far bigger than memory can be read as it is
/// decompressed: each member's header is skipped, its DEFLATE data inflated with the system's Compression framework,
/// and its trailer skipped. Members written one after another are read in turn. Bytes that don't start with gzip's
/// magic number pass through untouched, so a plain file reads the same way.
nonisolated final class GzipInflater {
    enum Failure: Error, Equatable {
        case corrupt
    }

    private enum Phase {
        /// Waiting for enough bytes to tell gzip from plain text.
        case sniffing
        case header
        case body
        /// Looking for the end of a member's trailer (its CRC, then its length mod 2³²) in what was read: the
        /// decoder may take more input than its DEFLATE data, so where that ended isn't known exactly. `carry` is
        /// what could still hold it.
        case trailer(size: UInt32, carry: [UInt8])
        /// After a member: another may follow.
        case between
        case plain
        /// Past the last member: anything more is ignored.
        case done
    }

    private static let chunkSize = 64 << 10

    private var phase = Phase.sniffing
    private var pending = Data()
    private var stream: UnsafeMutablePointer<compression_stream>?
    private var output = [UInt8](repeating: 0, count: GzipInflater.chunkSize)
    /// The member's length so far, mod 2³², to find its trailer.
    private var memberSize: UInt32 = 0
    /// The last bytes handed to the decoder before the current input, in case it took the trailer with them.
    private var recent: [UInt8] = []

    deinit {
        endStream()
    }

    /// The decompressed bytes that `data` completes.
    func push(_ data: Data) throws(Failure) -> Data {
        pending.append(data)
        var produced = Data()
        while try step(into: &produced) {}
        return produced
    }

    /// The input ended: an unfinished member is an error.
    func finish() throws(Failure) -> Data {
        switch phase {
        case .sniffing:
            defer { pending = Data() }
            return pending
        case .header, .body:
            throw .corrupt
        case .trailer, .between, .plain, .done:
            return Data()
        }
    }

    /// One step over `pending`; false when it needs more input (a finished member's trailer can still be found in
    /// what was read before, so a step runs even when nothing is pending).
    private func step(into produced: inout Data) throws(Failure) -> Bool {
        switch phase {
        case .sniffing:
            guard pending.count >= 2 else { return false }
            phase = pending.starts(with: [0x1F, 0x8B]) ? .header : .plain
        case .header:
            guard let length = try Self.headerLength(pending) else { return false }
            pending.removeFirst(length)
            try startStream()
            memberSize = 0
            recent = []
            phase = .body
        case .body:
            guard !pending.isEmpty else { return false }
            try inflate(into: &produced)
        case let .trailer(size, carry):
            return skipTrailer(size: size, carry: carry)
        case .between:
            guard pending.count >= 2 else { return false }
            // Another member, or padding after the last.
            phase = pending.starts(with: [0x1F, 0x8B]) ? .header : .done
        case .plain:
            guard !pending.isEmpty else { return false }
            produced.append(pending)
            pending = Data()
        case .done:
            pending = Data()
            return false
        }
        return true
    }

    private func skipTrailer(size: UInt32, carry: [UInt8]) -> Bool {
        let bytes = carry + [UInt8](pending)
        pending = Data()
        switch Self.trailerEnd(in: bytes, size: size) {
        case .found(let end):
            pending = Data(bytes[end...])
            phase = .between
            return true
        case .waiting(let from):
            phase = .trailer(size: size, carry: Array(bytes[from...]))
            return false
        }
    }

    private func inflate(into produced: inout Data) throws(Failure) {
        guard let stream else { throw .corrupt }
        let input = pending
        var status = COMPRESSION_STATUS_OK
        var consumed = 0
        input.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            guard let base = source.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.pointee.src_ptr = base
            stream.pointee.src_size = source.count
            output.withUnsafeMutableBufferPointer { buffer in
                guard let target = buffer.baseAddress else { return }
                repeat {
                    stream.pointee.dst_ptr = target
                    stream.pointee.dst_size = buffer.count
                    status = compression_stream_process(stream, 0)
                    let made = buffer.count - stream.pointee.dst_size
                    produced.append(target, count: made)
                    memberSize &+= UInt32(truncatingIfNeeded: made)
                } while status == COMPRESSION_STATUS_OK
                    && (stream.pointee.src_size > 0 || stream.pointee.dst_size == 0)
            }
            consumed = source.count - stream.pointee.src_size
        }
        pending.removeFirst(consumed)
        switch status {
        case COMPRESSION_STATUS_END:
            endStream()
            // The trailer is somewhere after the DEFLATE data, which ended within what was just handed over.
            phase = .trailer(size: memberSize, carry: recent + [UInt8](input.prefix(consumed)))
        case COMPRESSION_STATUS_OK:
            recent = Array((recent + input.prefix(consumed).suffix(Self.lookBehind)).suffix(Self.lookBehind))
        default:
            throw .corrupt
        }
    }

    private enum TrailerSearch: Equatable {
        /// The trailer ends here, and another member or the end of the file follows.
        case found(Int)
        /// More input is needed; keep the bytes from here.
        case waiting(Int)
    }

    /// How many bytes, before the input in which the decoder reported the end, may hold the trailer.
    private static let lookBehind = 64

    /// The end of the trailer for a member of `size` bytes: four bytes of its length (after four of CRC) followed by
    /// another member's magic number, or by nothing yet.
    private static func trailerEnd(in bytes: [UInt8], size: UInt32) -> TrailerSearch {
        let length = (0..<4).map { UInt8(truncatingIfNeeded: size >> (8 * $0)) }
        var index = 4
        while index + 4 <= bytes.count {
            if bytes[index..<index + 4].elementsEqual(length) {
                let rest = bytes[(index + 4)...]
                if rest.isEmpty || rest == [0x1F] { return .waiting(index - 4) }
                if rest.starts(with: [0x1F, 0x8B]) { return .found(index + 4) }
            }
            index += 1
        }
        return .waiting(max(0, bytes.count - 8))
    }

    private func startStream() throws(Failure) {
        endStream()
        let made = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        // COMPRESSION_ZLIB is raw DEFLATE (RFC 1951), which is what a gzip member holds.
        guard compression_stream_init(made, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
        else {
            made.deallocate()
            throw .corrupt
        }
        stream = made
    }

    private func endStream() {
        guard let stream else { return }
        compression_stream_destroy(stream)
        stream.deallocate()
        self.stream = nil
    }

    /// The length of the member header at the start of `bytes`; nil when more bytes are needed.
    static func headerLength(_ bytes: Data) throws(Failure) -> Int? {
        let data = [UInt8](bytes.prefix(64 << 10))
        guard data.count >= 10 else { return nil }
        // ID1 ID2, CM 8 (deflate), FLG, MTIME(4), XFL, OS.
        guard data[0] == 0x1F, data[1] == 0x8B, data[2] == 8, data[3] & 0xE0 == 0 else { throw .corrupt }
        let flags = data[3]
        var index = 10
        if flags & 0x04 != 0 {
            guard data.count >= index + 2 else { return nil }
            let extra = Int(data[index]) | (Int(data[index + 1]) << 8)
            index += 2 + extra
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {
            // A file name or comment, ending in a NUL.
            guard index < data.count, let end = data[index...].firstIndex(of: 0) else {
                if data.count == 64 << 10 { throw .corrupt }
                return nil
            }
            index = end + 1
        }
        if flags & 0x02 != 0 { index += 2 }
        return data.count >= index ? index : nil
    }
}
