import Foundation
import HTTPMPEG2Kit
import Testing
@testable import MediaSourceKit

/// Recording on a Bullpen server: the Record menu's options from the channel list, and the requests behind it.
/// The channel list is synthetic, shaped like a live server's: record links on the airings, not the channel.
@Suite("Bullpen recording", .timeLimit(.minutes(1)))
struct BullpenRecordingTests {
    static let channelKey = "ch:bullpen:ch/antenna-9-1"
    static let recordingPath = "/api/v1/recordings/01a16250-1111-7000-8000-000000000060"
    /// During the airing on now (01:00–04:30 UTC).
    static let duringTheGame = Date(timeIntervalSince1970: 1_795_226_400)

    static func channels(recording: String? = nil, recordLink: String = "/api/v1/recordings") -> Data {
        let recordingMember = recording.map { #""recording": "\#($0)","# } ?? ""
        return Data("""
        {"channels": [{
          "@type": "BroadcastChannel", "identifier": "bullpen:ch/antenna-9-1", "name": "KDDD-HD",
          "broadcastChannelId": "9.1", "lineupSource": "Antenna", "callSign": "KDDD",
          "onNow": {
            "@type": "BroadcastEvent", \(recordingMember)
            "identifier": "crid://bullpen.home.example/bullpen/ep/game",
            "startDate": "2026-11-21T01:00:00Z", "endDate": "2026-11-21T04:30:00Z",
            "publishedOn": {"@id": "bullpen:ch/antenna-9-1"},
            "workPerformed": {"@type": "TVEpisode", "name": "Valley at Ridge",
              "partOfSeries": {"@type": "TVSeries", "name": "College Football",
                               "identifier": "crid://bullpen.home.example/bullpen/series/football"}},
            "links": [
              {"rel": "https://centennialoss.org/bullpen/rel/record", "href": "\(recordLink)"},
              {"rel": "https://centennialoss.org/bullpen/rel/record-series", "href": "/api/v1/recording-rules"}]
          },
          "links": [{"rel": "alternate", "href": "/live/antenna-9-1/master.m3u8",
                     "type": "application/vnd.apple.mpegurl"}]
        }]}
        """.utf8)
    }

    static func recording(state: String, until: String = "2026-11-21T04:30:00Z") -> Data {
        Data(recordingJSON(state: state, until: until).utf8)
    }

    static func recordingJSON(state: String, until: String = "2026-11-21T04:30:00Z") -> String {
        """
        {"id": "01a16250-1111-7000-8000-000000000060", "state": "\(state)", "channel": "bullpen:ch/antenna-9-1",
         "program": "crid://bullpen.home.example/bullpen/ep/game", "title": "College Football",
         "episodeTitle": "Valley at Ridge", "from": "2026-11-21T01:00:00Z", "until": "\(until)",
         "links": [{"rel": "self", "href": "\(recordingPath)"}]}
        """
    }

    /// A refusal with Bullpen's Problem Details.
    static func problem(_ name: String, _ title: String, status: Int) -> RemoteResponse {
        let type = BullpenVocabulary.problem(name)
        return RemoteResponse(status: status,
                              body: Data(#"{"type":"\#(type)","title":"\#(title)","status":\#(status)}"#.utf8))
    }

    static func source(channels: Data = channels(), replies: [String: RemoteResponse] = [:],
                       documents: [String: Data] = [:]) async throws -> (BullpenSource, FixtureFetcher) {
        var all = try BullpenFixture.server().documents
        all["/api/v1/channels"] = channels
        all.merge(documents) { _, new in new }
        let fetcher = FixtureFetcher(documents: all, replies: replies)
        let source = BullpenFixture.source(fetcher)
        await source.setClock { duringTheGame }
        return (source, fetcher)
    }

    static func item(_ source: BullpenSource) -> MediaItemID {
        MediaItemID(source: source.id, key: channelKey)
    }

    @Test func theProgramOnNowCanBeRecordedAsAnAiringOrASeries() async throws {
        let (source, _) = try await Self.source()
        let options = try #require(try await source.recordingOptions(for: Self.item(source)))
        #expect(options.program.fullTitle == "College Football: Valley at Ridge")
        #expect(options.canRecordProgram)
        #expect(options.canRecordSeries)
        #expect(options.recording == nil)
    }

    @Test func nothingIsRecordableOnceTheGuideHasNothingOnNow() async throws {
        let (source, _) = try await Self.source()
        await source.setClock { Self.duringTheGame.addingTimeInterval(6 * 3600) }
        #expect(try await source.recordingOptions(for: Self.item(source)) == nil)
        // Nor a library item.
        #expect(try await source.recordingOptions(for: MediaItemID(source: source.id, key: "pub:x")) == nil)
    }

    @Test func recordingFromTheStartPostsTheAiringWithOneKey() async throws {
        let reply = RemoteResponse(status: 201, body: Self.recording(state: "recording"),
                                   headers: ["Location": Self.recordingPath])
        let (source, fetcher) = try await Self.source(replies: ["POST /api/v1/recordings": reply])
        let key = UUID()
        let status = try await source.record(Self.item(source), from: .programStart, key: key)
        #expect(status.state == .recording)
        #expect(status.id == "https://bullpen.home.example" + Self.recordingPath)
        #expect(status.title == "College Football: Valley at Ridge")
        let sent = try #require(fetcher.sent.first)
        #expect(sent.method == "POST")
        #expect(sent.headers["Idempotency-Key"] == key.uuidString.lowercased())
        #expect(sent.headers["Content-Type"] == "application/json")
        let body = try #require(try JSONSerialization.jsonObject(with: sent.body ?? Data()) as? [String: String])
        #expect(body == ["channel": "bullpen:ch/antenna-9-1", "program": "crid://bullpen.home.example/bullpen/ep/game",
                         "from": "program-start", "until": "program-end"])
        // The channel list is read again, so its airing shows the recording.
        _ = try await source.recordingOptions(for: Self.item(source))
        #expect(fetcher.requests.filter { $0 == "/api/v1/channels" }.count == 2)
    }

    @Test func recordingFromNowSaysNow() async throws {
        let reply = RemoteResponse(status: 201, body: Self.recording(state: "recording"))
        let (source, fetcher) = try await Self.source(replies: ["POST /api/v1/recordings": reply])
        _ = try await source.record(Self.item(source), from: .now, key: UUID())
        let body = try JSONSerialization.jsonObject(with: fetcher.sent.first?.body ?? Data()) as? [String: String]
        #expect(body?["from"] == "now")
    }

    @Test func aTunerConflictNamesTheRecordingsHoldingTheTunersAndOffersOtherAirings() async throws {
        let conflict = RemoteResponse(status: 409, body: try BullpenFixture.data("problem-tuner-conflict"))
        let made = RemoteResponse(status: 201, body: Self.recording(state: "scheduled"))
        let (source, fetcher) = try await Self.source(replies: ["POST /api/v1/recordings": conflict])
        var refused: RecordingConflict?
        do {
            _ = try await source.record(Self.item(source), from: .programStart, key: UUID())
        } catch RecordingFailure.tunerConflict(let conflict) {
            refused = conflict
        }
        let found = try #require(refused)
        #expect(found.detail == "every tuner is booked from 20:00 to 21:00")
        #expect(found.conflicting == ["Other Show: Finale"])
        let alternative = try #require(found.alternatives.first)
        #expect(found.alternatives.count == 1)
        #expect(alternative.program.fullTitle == "Example Show: Pilot")
        #expect(alternative.program.start == Date(timeIntervalSince1970: 1_791_770_400))
        #expect(alternative.channelName == "9.1 KDDD")

        // Recording the other airing asks for it by its channel and programme, from its start.
        let (again, sender) = try await Self.source(replies: ["POST /api/v1/recordings": made])
        let status = try await again.recordAlternative(alternative.id, key: UUID())
        #expect(status.state == .scheduled)
        let body = try JSONSerialization.jsonObject(with: sender.sent.first?.body ?? Data()) as? [String: String]
        #expect(body?["channel"] == "bullpen:ch/antenna-9-1")
        #expect(body?["program"] == "crid://centennialoss.org/bullpen/ep/01a16244-f82a-700d-a2d5-287f2fe44f6b")
        #expect(body?["from"] == "program-start")
        #expect(fetcher.sent.count == 1)
    }

    @Test func anAlternativeOnAnotherOriginIsRefused() async throws {
        let (source, fetcher) = try await Self.source()
        let handle = #"{"channel":"bullpen:ch/antenna-9-1","href":"https://elsewhere.example/api/v1/recordings"}"#
        await #expect(throws: RecordingFailure.programNotFound(nil)) {
            try await source.recordAlternative(handle, key: UUID())
        }
        #expect(fetcher.sent.isEmpty)
    }

    @Test func aTunerChannelFindsTheServersChannelByLineupSourceAndNumber() async throws {
        let (source, _) = try await Self.source()
        #expect(await source.liveChannel(for: ChannelKey(source: "antenna", guideNumber: "9.1")) == Self.item(source))
        #expect(await source.liveChannel(for: ChannelKey(source: "Cable", guideNumber: "9.1")) == nil)
        #expect(await source.liveChannel(for: ChannelKey(source: "Antenna", guideNumber: "9.2")) == nil)
    }

    @Test func otherRefusalsKeepTheServersMessage() async throws {
        let full = Self.problem("storage-full", "Recording storage is full", status: 507)
        let (source, _) = try await Self.source(replies: ["POST /api/v1/recordings": full])
        await #expect(throws: RecordingFailure.storageFull("Recording storage is full")) {
            try await source.record(Self.item(source), from: .now, key: UUID())
        }
    }

    @Test func aRecordLinkOffTheServersOriginIsNeverFollowed() async throws {
        let (source, fetcher) = try await Self.source(
            channels: Self.channels(recordLink: "https://elsewhere.example/api/v1/recordings"))
        await #expect(throws: RecordingFailure.programNotFound(nil)) {
            try await source.record(Self.item(source), from: .now, key: UUID())
        }
        #expect(fetcher.sent.isEmpty)
    }

    @Test func anAiringBeingRecordedShowsItsRecording() async throws {
        let (source, _) = try await Self.source(channels: Self.channels(recording: Self.recordingPath),
                                                documents: [Self.recordingPath: Self.recording(state: "recording")])
        let options = try #require(try await source.recordingOptions(for: Self.item(source)))
        #expect(options.recording?.state == .recording)
        #expect(options.recording?.id == "https://bullpen.home.example" + Self.recordingPath)
    }

    @Test func stoppingDeletesTheRecordingAndAFinishedOneSaysSo() async throws {
        let recordingID = "https://bullpen.home.example" + Self.recordingPath
        let (source, fetcher) = try await Self.source(
            replies: ["DELETE " + Self.recordingPath: RemoteResponse(status: 204)])
        try await source.stopRecording(recordingID, key: UUID())
        #expect(fetcher.sent.map(\.method) == ["DELETE"])
        #expect(fetcher.sent.first?.body == nil)

        let finished = Self.problem("recording-finished", "The recording has already finished", status: 409)
        let (late, _) = try await Self.source(replies: ["DELETE " + Self.recordingPath: finished])
        await #expect(throws: RecordingFailure.alreadyFinished) {
            try await late.stopRecording(recordingID, key: UUID())
        }
    }

    @Test func extendingPatchesTheEnd() async throws {
        let reply = RemoteResponse(status: 200, body: Self.recording(state: "recording", until: "2026-11-21T05:00:00Z"))
        let (source, fetcher) = try await Self.source(replies: ["PATCH " + Self.recordingPath: reply])
        let end = Date(timeIntervalSince1970: 1_795_237_200)
        let status = try await source.extendRecording("https://bullpen.home.example" + Self.recordingPath, until: end,
                                                      key: UUID())
        #expect(status.end == end)
        let sent = try #require(fetcher.sent.first)
        #expect(sent.headers["Content-Type"] == "application/merge-patch+json")
        let body = try JSONSerialization.jsonObject(with: sent.body ?? Data()) as? [String: String]
        #expect(body == ["until": "2026-11-21T05:00:00Z"])
    }

    @Test func aSeriesRuleFindsItsRecordingOfThisAiring() async throws {
        let rule = Data("""
        {"id": "rule-1", "series": "crid://bullpen.home.example/bullpen/series/football", "links": [],
         "scheduled": [\(Self.recordingJSON(state: "recording"))]}
        """.utf8)
        let (source, fetcher) = try await Self.source(
            replies: ["POST /api/v1/recording-rules": RemoteResponse(status: 201, body: rule)])
        let status = try await source.recordSeries(Self.item(source), key: UUID())
        #expect(status?.state == .recording)
        let body = try JSONSerialization.jsonObject(with: fetcher.sent.first?.body ?? Data()) as? [String: String]
        #expect(body == ["series": "crid://bullpen.home.example/bullpen/series/football"])
    }
}
