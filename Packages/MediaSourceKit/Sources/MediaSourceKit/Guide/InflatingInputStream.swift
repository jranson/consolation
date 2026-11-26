import Foundation

/// A file read as a stream, gunzipped on the way when it is gzip (`GzipInflater`), so `XMLParser(stream:)` can read
/// a guide of hundreds of megabytes while holding only a chunk of it. Synchronous: it is never scheduled on a run
/// loop.
nonisolated final class InflatingInputStream: InputStream {
    private static let readSize = 256 << 10

    private let handle: FileHandle
    private let inflater = GzipInflater()
    private var buffer = Data()
    private var offset = 0
    private var status = Stream.Status.notOpen
    private var failure: (any Error)?
    private var isAtEnd = false

    init(file: URL) throws {
        handle = try FileHandle(forReadingFrom: file)
        super.init(data: Data())
    }

    override func open() {
        guard status == .notOpen else { return }
        status = .open
    }

    override func close() {
        status = .closed
        try? handle.close()
    }

    override var streamStatus: Stream.Status { status }

    override var streamError: (any Error)? { failure }

    override var hasBytesAvailable: Bool { status == .open || status == .reading }

    override func read(_ target: UnsafeMutablePointer<UInt8>, maxLength length: Int) -> Int {
        guard status == .open || status == .reading else { return status == .atEnd ? 0 : -1 }
        while offset >= buffer.count {
            guard !isAtEnd else {
                status = .atEnd
                return 0
            }
            do {
                try refill()
            } catch {
                failure = error
                status = .error
                return -1
            }
        }
        let count = min(length, buffer.count - offset)
        buffer.withUnsafeBytes { bytes in
            guard let base = bytes.bindMemory(to: UInt8.self).baseAddress else { return }
            target.update(from: base + offset, count: count)
        }
        offset += count
        return count
    }

    override func getBuffer(_ buffer: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>,
                            length: UnsafeMutablePointer<Int>) -> Bool {
        false
    }

    override func property(forKey key: Stream.PropertyKey) -> Any? { nil }

    override func setProperty(_ property: Any?, forKey key: Stream.PropertyKey) -> Bool { false }

    override func schedule(in runLoop: RunLoop, forMode mode: RunLoop.Mode) {}

    override func remove(from runLoop: RunLoop, forMode mode: RunLoop.Mode) {}

    /// Reads and inflates until there is output or the file ends.
    private func refill() throws {
        status = .reading
        offset = 0
        buffer = Data()
        while buffer.isEmpty {
            let read = try handle.read(upToCount: Self.readSize) ?? Data()
            if read.isEmpty {
                buffer = try inflater.finish()
                isAtEnd = true
                return
            }
            buffer = try inflater.push(read)
        }
    }
}
