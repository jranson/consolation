import Foundation
import Testing
@testable import MediaSourceKit

/// The Server-Sent Events parser, the CloudEvent envelope and the reconnect backoff.
@Suite("Server-sent events")
struct ServerSentEventTests {
    private func events(_ text: String, maxEventBytes: Int = 1 << 20) -> [ServerSentEvent] {
        var parser = ServerSentEventParser(maxEventBytes: maxEventBytes)
        return parser.consume(Array(text.utf8))
    }

    @Test func aBlankLineSendsTheEventWithItsDataLinesJoined() {
        let parsed = events("id: 7\ndata: one\ndata: two\n\ndata: three\n\n")
        #expect(parsed == [ServerSentEvent(id: "7", data: "one\ntwo"), ServerSentEvent(id: "7", data: "three")])
    }

    @Test func linesEndInCarriageReturnLineFeedOrBoth() {
        let parsed = events("data: a\r\n\r\ndata: b\r\rdata: c\n\n")
        #expect(parsed.map(\.data) == ["a", "b", "c"])
    }

    @Test func commentsAndUnknownFieldsAreIgnoredAndNamesAreKept() {
        let parsed = events(": keep-alive\n\nretry: 3000\nfoo: bar\nevent: tick\ndata\ndata:x\n\n")
        #expect(parsed == [ServerSentEvent(event: "tick", data: "\nx")])
    }

    @Test func anEventWithoutDataIsNotSentButItsIDCounts() {
        var parser = ServerSentEventParser()
        #expect(parser.consume(Array("id: 41\n\nid: bad\u{0}id\nretry: 2500\nretry: soon\n\n".utf8)).isEmpty)
        #expect(parser.lastEventID == "41")
        #expect(parser.retry == .milliseconds(2500))
    }

    @Test func aByteOrderMarkBeforeTheFirstLineIsDropped() {
        #expect(events("\u{FEFF}data: first\n\n").map(\.data) == ["first"])
    }

    @Test func anOversizedEventIsDroppedAndTheNextOneArrives() {
        var parser = ServerSentEventParser(maxEventBytes: 32)
        let big = String(repeating: "x", count: 200)
        let parsed = parser.consume(Array("id: 1\ndata: \(big)\n\nid: 2\ndata: small\n\n".utf8))
        #expect(parsed == [ServerSentEvent(id: "2", data: "small")])
    }

    @Test func aCloudEventKeepsItsAttributesAndItsDataAsJSON() throws {
        let json = Data("""
        {"specversion":"1.0","id":"01a1","source":"/dvr","type":"org.example.recording.started",
         "time":"2026-11-21T01:00:04Z","subject":"recordings/42","datacontenttype":"application/json",
         "extra":true,"data":{"state":"recording","channel":"ch/9-1"}}
        """.utf8)
        let event = try CloudEvent(json: json)
        #expect(event.id == "01a1")
        #expect(event.source == "/dvr")
        #expect(event.type == "org.example.recording.started")
        #expect(event.subject == "recordings/42")
        #expect(event.time == Date(timeIntervalSince1970: 1_795_222_804))
        #expect(event.decodedData([String: String].self) == ["state": "recording", "channel": "ch/9-1"])
    }

    @Test func aCloudEventWithoutItsRequiredAttributesIsRefused() {
        for text in ["[]", "{}", #"{"specversion":"2.0","id":"1","source":"/","type":"t"}"#,
                     #"{"specversion":"1.0","source":"/","type":"t"}"#, "not json"] {
            #expect(throws: RemoteDocumentError.self) { try CloudEvent(json: Data(text.utf8)) }
        }
    }

    @Test func backoffDoublesWithJitterUpToItsCapAndStartsOverOnceOpen() {
        var backoff = ReconnectBackoff(base: .seconds(3), cap: .seconds(20))
        #expect(backoff.next(jitter: 1) == .seconds(3))
        #expect(backoff.next(jitter: 1) == .seconds(6))
        #expect(backoff.next(jitter: 0) == .seconds(6))
        #expect(backoff.next(jitter: 1) == .seconds(20))
        backoff.reset()
        #expect(backoff.next(jitter: 0) == .milliseconds(1500))
    }
}
