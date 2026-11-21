import Foundation
import Testing
@testable import MediaSourceKit

/// Bullpen's now-and-next guide on live channels, and the paging of long feeds.
@Suite("ChannelGuide", .timeLimit(.minutes(1)))
struct ChannelGuideTests {
    private static func date(_ text: String) -> Date {
        OPDSDates.parse(text)!
    }

    private static let football = ChannelGuide.Programme(
        title: "College Football", episodeTitle: "Valley at Ridge",
        start: date("2026-11-21T01:00:00Z"), end: date("2026-11-21T04:30:00Z"))
    private static let quiz = ChannelGuide.Programme(
        title: "Quiz Night", episodeTitle: "Quiz Night",
        start: date("2026-11-21T04:30:00Z"), end: date("2026-11-21T05:00:00Z"))

    @Test func liveChannelsCarryWhatIsOnNowAndNext() async throws {
        let source = BullpenFixture.source(try BullpenFixture.server())
        let channels = try await source.children(of: MediaItemID(source: source.id, key: "live:"), page: .all).items
        let guide = try #require(channels.first?.guide)
        #expect(guide.onNow == Self.football)
        // An episode titled like its series has no episode title of its own.
        #expect(guide.upNext == Self.quiz)
        #expect(guide.upNext?.episodeTitle == nil)
        #expect(guide.onNow?.fullTitle == "College Football: Valley at Ridge")
        #expect(guide.upNext?.fullTitle == "Quiz Night")
    }

    @Test func theSlotFollowsTheClock() {
        let guide = ChannelGuide(onNow: Self.football, upNext: Self.quiz)
        let during = Self.date("2026-11-21T03:00:00Z")
        #expect(guide.slot(at: during) == ChannelGuide.Slot(now: Self.football, next: Self.quiz))
        #expect(Self.football.remaining(at: during) == .seconds(90 * 60))
        #expect(abs(Self.football.fraction(at: during) - 120.0 / 210.0) < 0.0001)
        #expect(Self.football.fraction(at: Self.date("2026-11-20T00:00:00Z")) == 0)
        #expect(Self.football.fraction(at: Self.date("2026-11-22T00:00:00Z")) == 1)
        // After the first programme ends, the next one is on, and nothing is known after it.
        #expect(guide.slot(at: Self.date("2026-11-21T04:40:00Z")) == ChannelGuide.Slot(now: Self.quiz, next: nil))
        #expect(guide.slot(at: Self.date("2026-11-21T05:00:00Z")) == nil)
        // A clock behind the guide still shows what the server says is on, with no more than its length left.
        let early = Self.date("2026-11-21T00:00:00Z")
        #expect(guide.slot(at: early)?.now == Self.football)
        #expect(Self.football.remaining(at: early) == .seconds(210 * 60))
    }

    @Test func broadcastsWithoutTimesOrTitlesAreLeftOut() throws {
        let json = #"""
        {"channels": [
          {"identifier": "bullpen:ch/a", "broadcastChannelId": "2.1",
           "onNow": {"startDate": "2026-11-21T01:00:00Z", "workPerformed": {"name": "No end"}},
           "upNext": {"startDate": "2026-11-21T02:00:00Z", "endDate": "2026-11-21T01:00:00Z",
                      "workPerformed": {"name": "Ends before it starts"}}},
          {"identifier": "bullpen:ch/b", "broadcastChannelId": "4.1",
           "onNow": {"startDate": "2026-11-21T01:00:00Z", "endDate": "2026-11-21T02:00:00Z",
                     "workPerformed": {"name": "  "}},
           "upNext": {"startDate": "2026-11-21T02:00:00Z", "endDate": "2026-11-21T03:00:00Z",
                      "workPerformed": {"name": "Evening News"}}}
        ]}
        """#
        let channels = try JSONDecoder().decode(BullpenChannelList.self, from: Data(json.utf8)).channels
        #expect(channels.count == 2)
        #expect(channels[0].guide == nil)
        #expect(channels[1].guide?.onNow == nil)
        #expect(channels[1].guide?.upNext?.title == "Evening News")
    }

    @Test func aFullWindowOfALongerFeedHasANextPage() {
        let source = SourceID(raw: "bullpen:test")
        let read = (0..<5).map { MediaItem(id: MediaItemID(source: source, key: "pub:\($0)"), kind: .file,
                                           title: "\($0)") }
        let first = BullpenSource.page(read, with: PageRequest(limit: 5), serverHasMore: true)
        #expect(first.items.count == 5)
        #expect(first.next == PageRequest(offset: 5, limit: 5))
        #expect(first.total == nil)
        // A page cap that stopped short still asks on from where it got to.
        let short = BullpenSource.page(read, with: PageRequest(offset: 2, limit: 10), serverHasMore: true)
        #expect(short.next == PageRequest(offset: 5, limit: 10))
        // Once the server has nothing more, the last page has no next.
        let last = BullpenSource.page(read, with: PageRequest(limit: 5), serverHasMore: false)
        #expect(last.next == nil)
        #expect(last.total == 5)
        #expect(BullpenSource.page([], with: PageRequest(offset: 5, limit: 5), serverHasMore: true).next == nil)
    }
}
