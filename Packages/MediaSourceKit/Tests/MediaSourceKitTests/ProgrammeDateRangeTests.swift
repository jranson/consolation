import Foundation
import PlaybackKit
import Testing
@testable import MediaSourceKit

/// Programme boundaries and the wall clock in an HLS media playlist. The playlist is synthetic, shaped like a
/// packager's live playlist: a date on the first segment and after a discontinuity, one date range per programme.
@Suite("Programme date ranges")
struct ProgrammeDateRangeTests {
    static let programClass = "https://centennialoss.org/bullpen/ns/program"

    static let playlist = """
    #EXTM3U
    #EXT-X-VERSION:6
    #EXT-X-TARGETDURATION:2
    #EXT-X-MEDIA-SEQUENCE:1200
    #EXT-X-DATERANGE:ID="ep-8f3a",CLASS="\(programClass)",START-DATE="2026-10-11T20:00:00Z",\
    PLANNED-DURATION=3600,X-CRID="crid://bullpen.home.example/ep/8f3a",\
    X-SERIES-CRID="crid://bullpen.home.example/series/51c2",X-TITLE="Example Show, Live"
    #EXT-X-DATERANGE:ID="ad-1",CLASS="com.example.ad",START-DATE="2026-10-11T20:10:00Z",DURATION=120.5
    #EXT-X-PROGRAM-DATE-TIME:2026-10-11T20:58:00.000Z
    #EXTINF:2.000,
    seg1200.ts
    #EXTINF:2.000,
    seg1201.ts
    #EXT-X-DISCONTINUITY
    #EXT-X-PROGRAM-DATE-TIME:2026-10-11T20:59:58Z
    #EXTINF:2.000,
    seg1202.ts
    #EXT-X-DATERANGE:ID="ep-9c41",CLASS="\(programClass)",START-DATE="2026-10-11T21:00:00Z",\
    PLANNED-DURATION=1800,X-CRID="crid://bullpen.home.example/ep/9c41",X-TITLE="Late News"
    #EXTINF:2.000,
    seg1203.ts
    #EXT-X-DATERANGE:ID="broken",START-DATE="not a date",X-TITLE="Skipped"
    #EXT-X-DATERANGE:CLASS="\(programClass)",START-DATE="2026-10-11T22:00:00Z"
    """

    static func date(_ text: String) -> Date {
        (try? Date(text, strategy: .iso8601)) ?? .distantPast
    }

    @Test func programmesAreReadWithTheirTimesAndThePackagersAttributes() {
        let ranges = ProgrammeDateRange.ranges(inPlaylist: Self.playlist, ofClass: Self.programClass)
        #expect(ranges.map(\.id) == ["ep-8f3a", "ep-9c41"])
        let show = ranges[0]
        #expect(show.title == "Example Show, Live")
        #expect(show.programmeID == "crid://bullpen.home.example/ep/8f3a")
        #expect(show.seriesID == "crid://bullpen.home.example/series/51c2")
        #expect(show.start == Self.date("2026-10-11T20:00:00Z"))
        #expect(show.end == Self.date("2026-10-11T21:00:00Z"))
        #expect(show.isPlanned)
        #expect(show.programme?.title == "Example Show, Live")
        #expect(ranges[1].seriesID == nil)
    }

    @Test func everyClassIsReadWithoutAFilterAndBadTagsAreSkipped() {
        let ranges = ProgrammeDateRange.ranges(inPlaylist: Self.playlist)
        #expect(ranges.map(\.id) == ["ep-8f3a", "ad-1", "ep-9c41"])
        #expect(ranges[1].end == Self.date("2026-10-11T20:12:00Z").addingTimeInterval(0.5))
        #expect(!ranges[1].isPlanned)
    }

    @Test func theProgrammeOnAtADateIsTheLatestOneStarted() {
        let ranges = ProgrammeDateRange.ranges(inPlaylist: Self.playlist, ofClass: Self.programClass)
        #expect(ProgrammeDateRange.current(in: ranges, at: Self.date("2026-10-11T20:59:59Z"))?.id == "ep-8f3a")
        #expect(ProgrammeDateRange.current(in: ranges, at: Self.date("2026-10-11T21:00:00Z"))?.id == "ep-9c41")
        #expect(ProgrammeDateRange.current(in: ranges, at: Self.date("2026-10-11T19:00:00Z")) == nil)
        #expect(ProgrammeDateRange.current(in: ranges, at: Self.date("2026-10-11T23:00:00Z")) == nil)
    }

    @Test func aLaterTagWithTheSameIDClosesAnOpenRange() {
        let text = """
        #EXT-X-DATERANGE:ID="game",START-DATE="2026-10-11T20:00:00Z",PLANNED-DURATION=10800,X-TITLE="The Game"
        #EXT-X-DATERANGE:ID="game",START-DATE="2026-10-11T20:00:00Z",END-DATE="2026-10-11T23:42:10Z"
        """
        let ranges = ProgrammeDateRange.ranges(inPlaylist: text)
        #expect(ranges.count == 1)
        #expect(ranges[0].end == Self.date("2026-10-11T23:42:10Z"))
        #expect(!ranges[0].isPlanned)
        #expect(ranges[0].title == "The Game")
    }

    @Test func thePlaylistClockTurnsPositionsIntoDatesAcrossADiscontinuity() throws {
        let clock = try #require(PlaylistClock(playlist: Self.playlist))
        #expect(clock.anchors.map(\.offset) == [0, 4])
        #expect(clock.duration == 8)
        #expect(clock.date(atOffset: 1) == Self.date("2026-10-11T20:58:01Z"))
        // After the discontinuity the second date counts, not the first plus four seconds.
        #expect(clock.date(atOffset: 5) == Self.date("2026-10-11T20:59:59Z"))
        #expect(clock.offset(at: Self.date("2026-10-11T21:00:01Z")) == 7)
        #expect(clock.offset(at: Self.date("2026-10-11T20:00:00Z")) == nil)
        #expect(clock.offset(at: Self.date("2026-10-11T22:00:00Z")) == nil)
        #expect(PlaylistClock(playlist: "#EXTM3U\n#EXTINF:2,\nseg.ts") == nil)
    }

    @Test func attributeListsKeepCommasInsideQuotes() {
        let attributes = HLSAttributeList.parse(#"ID="a,b", DURATION=1.5,X-NOTE="x=y",END-ON-NEXT=YES"#)
        #expect(attributes == ["ID": "a,b", "DURATION": "1.5", "X-NOTE": "x=y", "END-ON-NEXT": "YES"])
    }

    /// AVPlayer hands the engine its date ranges as attributes; the end is worked out as from playlist text.
    @Test func anEnginesRangesBecomeProgrammesWithTheirEnds() {
        let eight = Date(timeIntervalSince1970: 1_795_291_200)
        let program = BullpenVocabulary.programClass
        let ranges = [
            PlaybackDateRange(id: "news", rangeClass: program, start: eight,
                              attributes: ["X-TITLE": "News", "PLANNED-DURATION": "1800"]),
            PlaybackDateRange(id: "show", rangeClass: program, start: eight.addingTimeInterval(1800),
                              end: eight.addingTimeInterval(5400), attributes: ["X-TITLE": "Show"]),
            PlaybackDateRange(id: "ad", rangeClass: "com.example.ad", start: eight.addingTimeInterval(600),
                              attributes: ["X-TITLE": "Advert", "DURATION": "30"]),
            PlaybackDateRange(id: "untitled", rangeClass: program, start: eight.addingTimeInterval(5400),
                              attributes: ["DURATION": "600"])
        ]
        let news = ProgrammeDateRange(ranges[0])
        #expect(news.isPlanned)
        #expect(news.end == eight.addingTimeInterval(1800))
        #expect(news.title == "News")
        #expect(ProgrammeDateRange(ranges[1]).end == eight.addingTimeInterval(5400))

        let tenPast = eight.addingTimeInterval(610)
        #expect(ProgrammeDateRange.programme(in: ranges, at: tenPast, ofClass: program)?.title == "News")
        // Any class: the latest range that has started wins.
        #expect(ProgrammeDateRange.programme(in: ranges, at: tenPast)?.title == "Advert")
        #expect(ProgrammeDateRange.programme(in: ranges, at: eight.addingTimeInterval(3600))?.title == "Show")
        // A range without a title is no programme.
        #expect(ProgrammeDateRange.programme(in: ranges, at: eight.addingTimeInterval(5500)) == nil)
    }
}
