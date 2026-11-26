import Foundation
import Synchronization
import Testing
@testable import MediaSourceKit

/// Bullpen's event stream: what an event drops and republishes, and how the connection resumes.
@Suite("Bullpen events", .timeLimit(.minutes(1)))
struct BullpenEventTests {
    /// An SSE message carrying one of Bullpen's CloudEvents.
    static func message(_ eventID: String, _ type: String, subject: String, data: String = "{}")
        -> ServerSentEventUpdate {
        .event(ServerSentEvent(id: eventID, data: """
        {"specversion":"1.0","id":"\(eventID)","source":"/dvr","type":"org.centennialoss.bullpen.\(type)",\
        "time":"2026-11-21T01:00:04Z","subject":"\(subject)","datacontenttype":"application/json","data":\(data)}
        """))
    }

    static let started = message("01a2-0001", "recording.started",
                                 subject: "recordings/01a16250-1111-7000-8000-000000000060",
                                 data: #"{"state":"recording","channel":"bullpen:ch/antenna-9-1"}"#)

    /// A source whose catalog offers events, already read (a follower waits for that), and its scripted stream.
    static func source(_ connector: ScriptedEvents) async throws -> (BullpenSource, FixtureFetcher) {
        let catalog = try BullpenFixture.openCatalog()
        var root = try #require(try JSONSerialization.jsonObject(with: catalog) as? [String: Any])
        var linkset = try #require(root["linkset"] as? [[String: Any]])
        linkset[0][BullpenVocabulary.events] = [["href": "/api/v1/events", "type": "text/event-stream"]]
        root["linkset"] = linkset
        let fetcher = try BullpenFixture.server(catalog: try JSONSerialization.data(withJSONObject: root))
        let source = BullpenSource(id: .bullpen(serverID: "bullpen:01a16244-0000-7000-8000-00000000c0de"),
                                   name: "Bullpen on den",
                                   client: BullpenClient(baseURL: BullpenFixture.base, fetcher: fetcher),
                                   events: connector)
        await source.setEventCatalogPoll(.milliseconds(10))
        return (source, fetcher)
    }

    /// The changes a source reports until `count` have arrived.
    static func changes(_ source: BullpenSource, count: Int, while work: () async throws -> Void) async throws
        -> [LibraryChange] {
        let stream = await source.changes()
        try await work()
        var seen: [LibraryChange] = []
        for await change in stream {
            seen.append(change)
            if seen.count == count { break }
        }
        return seen
    }

    @Test func nothingConnectsBeforeTheServerWasRead() async throws {
        let connector = ScriptedEvents([[.open]])
        let (source, fetcher) = try await Self.source(connector)
        let follower = Task { await source.followEvents() }
        try await Task.sleep(for: .milliseconds(80))
        #expect(connector.connections.isEmpty)
        #expect(fetcher.requests.isEmpty)
        follower.cancel()
        await follower.value
    }

    @Test func aRecordingEventDropsTheChannelListAndIsPassedOn() async throws {
        let connector = ScriptedEvents([[.open, Self.started]])
        let (source, fetcher) = try await Self.source(connector)
        _ = try await source.children(of: MediaItemID(source: source.id, key: BullpenSource.liveKey), page: .all)
        let follower = Task { await source.followEvents() }
        let seen = try await Self.changes(source, count: 3) {}
        follower.cancel()
        let recordingID = "https://bullpen.home.example/api/v1/recordings/01a16250-1111-7000-8000-000000000060"
        #expect(seen == [
            .following(false), .following(true),
            .recording(RecordingStatus(id: recordingID, state: .recording),
                       channel: MediaItemID(source: source.id, key: "ch:bullpen:ch/antenna-9-1"), problem: nil)
        ])
        #expect(connector.connections.first?.url.path() == "/api/v1/events")
        // The channel list is asked for again.
        _ = try await source.children(of: MediaItemID(source: source.id, key: BullpenSource.liveKey), page: .all)
        #expect(fetcher.requests.filter { $0 == "/api/v1/channels" }.count == 2)
    }

    @Test func aLibraryEventPublishesTheShelvesAgain() async throws {
        let connector = ScriptedEvents([[.open, Self.message("01a2-0002", "library.changed",
                                                              subject: "/opds/recordings.json")]])
        let (source, fetcher) = try await Self.source(connector)
        var shelves = await source.shelfContributions().makeAsyncIterator()
        _ = await shelves.next()
        let readsBefore = fetcher.requests.filter { $0 == "/opds/root.json" }.count
        let follower = Task { await source.followEvents() }
        _ = await shelves.next()
        follower.cancel()
        #expect(fetcher.requests.filter { $0 == "/opds/root.json" }.count == readsBefore + 1)
    }

    @Test func aDroppedStreamResumesAfterTheLastEvent() async throws {
        let connector = ScriptedEvents([[.open, .retry(.milliseconds(500)), Self.started], [.open]])
        let (source, _) = try await Self.source(connector)
        _ = try await source.currentCatalog()
        let follower = Task { await source.followEvents() }
        // following(false), true, the recording, false (dropped), true (reconnected).
        let seen = try await Self.changes(source, count: 5) {}
        follower.cancel()
        #expect(seen.last == .following(true))
        #expect(connector.connections.map(\.lastEventID) == [nil, "01a2-0001"])
    }

    @Test func aFailedRecordingSaysWhyAndUnknownEventsAreIgnored() async throws {
        let failed = Self.message("01a2-0004", "recording.failed", subject: "recordings/60", data: """
        {"state":"failed","channel":"bullpen:ch/antenna-9-1",\
        "problem":"https://centennialoss.org/bullpen/problems/signal-lost"}
        """)
        let connector = ScriptedEvents([[.open, Self.message("01a2-0003", "tuners.changed", subject: "tuners"),
                                         .event(ServerSentEvent(id: "x", data: "not json")), failed]])
        let (source, _) = try await Self.source(connector)
        _ = try await source.currentCatalog()
        let follower = Task { await source.followEvents() }
        let seen = try await Self.changes(source, count: 3) {}
        follower.cancel()
        guard case let .recording(status, _, problem) = seen.last else {
            Issue.record("expected the failed recording, got \(String(describing: seen.last))")
            return
        }
        #expect(status.state == .failed)
        #expect(problem == "The channel's signal was lost.")
    }

    @Test func aServerThatAsksForSignInOrHasNoEventsIsLeftAlone() async throws {
        let connector = ScriptedEvents([], failure: RemoteDocumentError.status(401, nil))
        let (source, _) = try await Self.source(connector)
        _ = try await source.currentCatalog()
        await source.followEvents()
        #expect(connector.connections.count == 1)

        let plain = BullpenFixture.source(try BullpenFixture.server())
        _ = try await plain.currentCatalog()
        await plain.followEvents()
    }
}

/// Plays scripted event streams, one per connection; after the last script a connection stays open and silent.
final class ScriptedEvents: ServerSentEventConnecting {
    struct Connection: Equatable {
        var url: URL
        var lastEventID: String?
    }

    private let scripts: Mutex<[[ServerSentEventUpdate]]>
    private let made = Mutex<[Connection]>([])
    private let failure: (any Error)?

    init(_ scripts: [[ServerSentEventUpdate]], failure: (any Error)? = nil) {
        self.scripts = Mutex(scripts)
        self.failure = failure
    }

    var connections: [Connection] { made.withLock { $0 } }

    func updates(at url: URL, lastEventID: String?) -> AsyncThrowingStream<ServerSentEventUpdate, any Error> {
        made.withLock { $0.append(Connection(url: url, lastEventID: lastEventID)) }
        let script = scripts.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        return AsyncThrowingStream { continuation in
            if let failure { return continuation.finish(throwing: failure) }
            guard let script else { return }
            for update in script { continuation.yield(update) }
            continuation.finish()
        }
    }
}
