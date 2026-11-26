import Foundation
import Testing
@testable import MediaSourceKit

/// Gunzipping a piece at a time: any split of the input gives the same bytes, members follow one another, plain
/// bytes pass through, and damaged or cut-off input is an error.
@Suite("Gzip inflater", .timeLimit(.minutes(1)))
struct GzipInflaterTests {
    static func bytes(_ name: String) throws -> Data {
        try Data(contentsOf: XMLTVGuideTests.fixture(name))
    }

    static func inflate(_ data: Data, pieceSize: Int) throws -> Data {
        let inflater = GzipInflater()
        var out = Data()
        var index = data.startIndex
        while index < data.endIndex {
            let next = min(index + pieceSize, data.endIndex)
            out.append(try inflater.push(data[index..<next]))
            index = next
        }
        out.append(try inflater.finish())
        return out
    }

    @Test(arguments: [1, 7, 4096])
    func anySplitGivesTheSameBytes(_ pieceSize: Int) throws {
        let plain = try XMLTVGuideTests.sample
        #expect(try Self.inflate(Self.bytes("sample.xml.gz"), pieceSize: pieceSize) == plain)
        #expect(try Self.inflate(Self.bytes("members.xml.gz"), pieceSize: pieceSize) == plain)
    }

    @Test func plainBytesPassThrough() throws {
        let plain = try XMLTVGuideTests.sample
        #expect(try Self.inflate(plain, pieceSize: 100) == plain)
        #expect(try Self.inflate(Data("x".utf8), pieceSize: 1) == Data("x".utf8))
    }

    @Test func aCutOffFileIsAnError() throws {
        let zipped = try Self.bytes("sample.xml.gz")
        #expect(throws: GzipInflater.Failure.corrupt) {
            _ = try Self.inflate(zipped.prefix(zipped.count / 2), pieceSize: 64)
        }
    }

    @Test func damagedDataIsAnError() throws {
        var zipped = try Self.bytes("sample.xml.gz")
        for index in 12..<40 { zipped[index] = 0xFF }
        #expect(throws: GzipInflater.Failure.corrupt) { _ = try Self.inflate(zipped, pieceSize: 4096) }
    }

    @Test func headersWithANameCommentAndExtraFieldAreSkipped() throws {
        var header: [UInt8] = [0x1F, 0x8B, 8, 0x04 | 0x08 | 0x10 | 0x02, 0, 0, 0, 0, 0, 3]
        header += [3, 0, 1, 2, 3]
        header += Array("guide.xml".utf8) + [0]
        header += Array("a comment".utf8) + [0]
        header += [0xAA, 0xBB]
        #expect(try GzipInflater.headerLength(Data(header)) == header.count)
        #expect(try GzipInflater.headerLength(Data(header.prefix(header.count - 1))) == nil)
        #expect(try GzipInflater.headerLength(Data(header.prefix(14))) == nil)
        #expect(throws: GzipInflater.Failure.corrupt) {
            _ = try GzipInflater.headerLength(Data([0x1F, 0x8B, 9, 0, 0, 0, 0, 0, 0, 0]))
        }
    }
}
