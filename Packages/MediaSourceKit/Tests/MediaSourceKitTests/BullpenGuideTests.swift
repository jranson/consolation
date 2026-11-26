import Foundation
import HTTPMPEG2Kit
import Testing
@testable import MediaSourceKit

/// The guide of a Bullpen server: a window of airings per channel, the handles that record them, and the
/// conditional request for a window read before. The window is synthetic, shaped like a live server's.
@Suite("Bullpen guide", .timeLimit(.minutes(1)))
struct BullpenGuideTests {
    static let start = Date(timeIntervalSince1970: 1_795_219_200) // 2026-11-21T00:00:00Z
    static let recordingPath = BullpenRecordingTests.recordingPath

    static func event(_ crid: String, _ from: String, _ until: String, series: String? = "College Football",
                      episode: String, channel: String = "bullpen:ch/antenna-9-1", extra: String = "") -> String {
        let partOfSeries = series.map {
            #", "partOfSeries": {"@type": "TVSeries", "name": "\#($0)", "identifier": "crid://x/series/1"}"#
        } ?? ""
        return """
        {"@type": "BroadcastEvent", "identifier": "crid://bullpen.home.example/bullpen/ep/\(crid)", \(extra)
         "startDate": "2026-11-21T\(from):00Z", "endDate": "2026-11-21T\(until):00Z",
         "publishedOn": {"@id": "\(channel)"},
         "workPerformed": {"@type": "TVEpisode", "name": "\(episode)", "description": "About \(episode).",
           "episodeNumber": 8, "partOfSeason": {"seasonNumber": 2}, "isNew": true\(partOfSeries)},
         "links": [
           {"rel": "https://centennialoss.org/bullpen/rel/record", "href": "/api/v1/recordings"},
           {"rel": "https://centennialoss.org/bullpen/rel/record-series", "href": "/api/v1/recording-rules"}]}
        """
    }

    static func window(_ events: [String]) -> RemoteResponse {
        let body = #"{"@context": "https://schema.org", "events": [\#(events.joined(separator: ","))]}"#
        return RemoteResponse(status: 200, body: Data(body.utf8), headers: ["ETag": "\"v1\""])
    }

    static let events = [
        event("news", "04:30", "05:00", series: nil, episode: "Late News"),
        event("game", "01:00", "04:30", episode: "Valley at Ridge", extra: #""recording": "\#(recordingPath)","#),
        event("hidden", "01:00", "02:00", episode: "Elsewhere", channel: "bullpen:ch/antenna-99-9")
    ]

    static func source(_ extra: [String: RemoteResponse] = [:]) async throws -> (BullpenSource, FixtureFetcher) {
        var replies = ["GET /api/v1/guide": window(events)]
        replies.merge(extra) { _, new in new }
        return try await BullpenRecordingTests.source(replies: replies)
    }

    @Test func aWindowListsEachShownChannelsAiringsInOrder() async throws {
        let (source, fetcher) = try await Self.source()
        let end = Self.start.addingTimeInterval(12 * 3600)
        let window = try #require(try await source.guide(from: Self.start, to: end))
        #expect(window.listings.count == 1)
        let listing = try #require(window.listing(for: ChannelKey(source: "antenna", guideNumber: "9.1")))
        #expect(listing.item == BullpenRecordingTests.item(source))
        #expect(listing.airings.map(\.program.fullTitle) == ["College Football: Valley at Ridge", "Late News"])
        let game = listing.airings[0]
        #expect(game.summary == "About Valley at Ridge.")
        #expect(game.episodeLabel == "S2 E8")
        #expect(game.isNew)
        #expect(game.canRecordSeries)
        #expect(game.recordingID == "https://bullpen.home.example" + Self.recordingPath)
        #expect(!listing.airings[1].canRecordSeries)
        let query = try #require(fetcher.sent.first?.url.query(percentEncoded: false))
        #expect(query == "start=2026-11-21T00:00:00Z&end=2026-11-21T12:00:00Z")
    }

    @Test func oneRequestSpansAtMostADay() async throws {
        let (source, fetcher) = try await Self.source()
        let window = try #require(try await source.guide(from: Self.start,
                                                         to: Self.start.addingTimeInterval(72 * 3600)))
        #expect(window.end == Self.start.addingTimeInterval(24 * 3600))
        #expect(fetcher.sent.first?.url.query(percentEncoded: false)?.hasSuffix("end=2026-11-22T00:00:00Z") == true)
    }

    @Test func theSameWindowIsAskedForAgainWithItsETagAndKeptWhenUnchanged() async throws {
        let (source, fetcher) = try await Self.source()
        let end = Self.start.addingTimeInterval(6 * 3600)
        let first = try await source.guide(from: Self.start, to: end)
        let second = try await source.guide(from: Self.start, to: end)
        #expect(first == second)
        #expect(fetcher.sent.map { $0.headers["If-None-Match"] } == [nil, "\"v1\""])
        // Another window is a plain request.
        _ = try await source.guide(from: end, to: end.addingTimeInterval(3600))
        #expect(fetcher.sent.last?.headers["If-None-Match"] == nil)
    }

    @Test func aServerWithoutAGuideHasNone() async throws {
        var catalog = try #require(try JSONSerialization.jsonObject(with: BullpenFixture.openCatalog())
            as? [String: Any])
        var linkset = try #require(catalog["linkset"] as? [[String: Any]])
        linkset[0][BullpenVocabulary.guide] = nil
        catalog["linkset"] = linkset
        let (source, fetcher) = try await BullpenRecordingTests.source(
            documents: ["/.well-known/api-catalog": try JSONSerialization.data(withJSONObject: catalog)])
        #expect(try await source.guide(from: Self.start, to: Self.start.addingTimeInterval(3600)) == nil)
        #expect(fetcher.sent.isEmpty)
    }

    @Test func aGuideAiringRecordsFromItsStartAndMakesASeriesRule() async throws {
        let made = RemoteResponse(status: 201, body: BullpenRecordingTests.recording(state: "scheduled"),
                                  headers: ["Location": Self.recordingPath])
        let rule = RemoteResponse(status: 201, body: Data("""
        {"id": "rule-1", "scheduled": [\(BullpenRecordingTests.recordingJSON(state: "scheduled"))]}
        """.utf8))
        let (source, fetcher) = try await Self.source(["POST /api/v1/recordings": made,
                                                       "POST /api/v1/recording-rules": rule])
        let window = try #require(try await source.guide(from: Self.start,
                                                         to: Self.start.addingTimeInterval(6 * 3600)))
        let game = try #require(window.listings.first?.airings.first)
        let handle = try #require(game.recordHandle)
        let status = try await source.recordAlternative(handle, key: UUID())
        #expect(status.state == .scheduled)
        let body = try #require(fetcher.sent.last?.body)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(sent["program"] == "crid://bullpen.home.example/bullpen/ep/game")
        #expect(sent["from"] == "program-start")
        let series = try await source.recordSeries(airing: handle, key: UUID())
        #expect(series?.id == "https://bullpen.home.example" + Self.recordingPath)
        let ruleBody = try #require(fetcher.sent.last?.body)
        let sentRule = try JSONSerialization.jsonObject(with: ruleBody) as? [String: String]
        #expect(sentRule == ["series": "crid://x/series/1"])
        // An airing without a series makes no rule.
        let news = try #require(window.listings.first?.airings.last?.recordHandle)
        await #expect(throws: RecordingFailure.programNotFound(nil)) {
            _ = try await source.recordSeries(airing: news, key: UUID())
        }
    }

    @Test func aListingDropsOverlapsAndFindsWhatIsOn() {
        let base = Self.start
        func airing(_ name: String, _ from: Double, _ until: Double) -> GuideAiring {
            GuideAiring(id: name, program: .init(title: name, start: base.addingTimeInterval(from * 60),
                                                 end: base.addingTimeInterval(until * 60)))
        }
        let listing = GuideListing(airings: [airing("b", 30, 60), airing("a", 0, 30), airing("stale", 10, 40)])
        #expect(listing.airings.map(\.id) == ["a", "b"])
        #expect(listing.airing(at: base.addingTimeInterval(30 * 60))?.id == "b")
        #expect(listing.airing(at: base.addingTimeInterval(3600)) == nil)
        #expect(listing.airings(from: base.addingTimeInterval(29 * 60), to: base.addingTimeInterval(31 * 60))
            .map(\.id) == ["a", "b"])
    }
}
