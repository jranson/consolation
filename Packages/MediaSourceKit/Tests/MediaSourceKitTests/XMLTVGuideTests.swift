import Foundation
import HTTPMPEG2Kit
import Testing
@testable import MediaSourceKit

/// XMLTV documents: channels matched to a lineup by number, name or call sign, programmes with times in any offset
/// and only within the time asked for, gzipped files, and documents that aren't XMLTV. The samples are synthetic
/// (`Fixtures/xmltv`).
@Suite("XMLTV guide", .timeLimit(.minutes(1)))
struct XMLTVGuideTests {
    static let eight = Date(timeIntervalSince1970: 1_795_291_200) // 2026-11-21 20:00 UTC

    static func fixture(_ name: String) throws -> URL {
        try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/xmltv"))
    }

    static var sample: Data {
        get throws { try Data(contentsOf: fixture("sample.xml")) }
    }

    static func key(_ number: String) -> ChannelKey {
        ChannelKey(source: "Antenna", guideNumber: number)
    }

    /// 9.1 by number, 702 by `lcn`, 30.1 by name, 12.1 by call sign; 12.3 shares 12.1's call sign and 40.1 is in
    /// no document.
    static let lineup = [
        ("9.1", "KDDD-HD"), ("702", "NEWS"), ("30.1", "Example Movies"), ("12.1", "WEEEDT1"), ("12.3", "WEEE"),
        ("40.1", "KZZZ")
    ].map { XMLTVGuide.LineupChannel(key: key($0), name: $1) }

    @Test func channelsMatchByNumberThenNameThenCallSign() throws {
        let guide = try XMLTVGuide(data: Self.sample, lineup: Self.lineup)
        #expect(guide.channelCount == 5)
        #expect(guide.matches == [Self.key("9.1"): "kddd.example", Self.key("702"): "cable.example",
                                  Self.key("30.1"): "movies.example", Self.key("12.1"): "weee.example"])
        // The unmatched channel's programmes aren't kept.
        #expect(guide.programmes["nameless.example"] == nil)
    }

    @Test func aCallSignGoesToItsStationsLowestChannel() {
        let channels = [XMLTVGuide.Channel(id: "one", names: ["KAAA-DT"])]
        let lineup = [("5.2", "KAAA"), ("5.1", "KAAA-HD"), ("5.3", "KAAA-D3")].map {
            XMLTVGuide.LineupChannel(key: Self.key($0), name: $1)
        }
        #expect(XMLTVGuide.match(channels, to: lineup) == [Self.key("5.1"): "one"])
        let cable = lineup.map { item in
            XMLTVGuide.LineupChannel(key: ChannelKey(source: "Cable", guideNumber: "1\(item.key.guideNumber)"),
                                     name: item.name)
        }
        #expect(XMLTVGuide.match(channels, to: lineup + cable).count == 2)
    }

    @Test func callSignsAreReadFromCommonChannelNames() {
        for name in ["KDDD", "KDDD-DT", "kddd-hd", "KDDDDT1", "KDDD-TV", "KDDD DT", "KDDD-LD", "KDDD_CD"] {
            #expect(XMLTVGuide.callSign(name) == "KDDD", "\(name)")
        }
        #expect(XMLTVGuide.callSign("WEEE-DT") == "WEEE")
        #expect(XMLTVGuide.callSign("KYW") == "KYW")
        for name in ["KDDD-DT2", "KDDD 2", "Example Movies", "NEWS", "9.1", "KDDD News", "K1DD", ""] {
            #expect(XMLTVGuide.callSign(name) == nil, "\(name)")
        }
    }

    @Test func guideNumbersComeFromANameOrTheLCN() {
        #expect(XMLTVGuide.guideNumber("9-1") == "9.1")
        #expect(XMLTVGuide.guideNumber(" 20.4 ") == "20.4")
        #expect(XMLTVGuide.guideNumber("9.1 KDDD") == nil)
        #expect(XMLTVGuide.guideNumber("1.2.3") == nil)
        #expect(XMLTVGuide.guideNumber("KDDD") == nil)
    }

    @Test func programmesAreReadInStartOrderWithTheirDetails() throws {
        let guide = try XMLTVGuide(data: Self.sample, lineup: Self.lineup)
        let shows = try #require(guide.programmes["kddd.example"])
        #expect(shows.map(\.program.title) == ["Earlier Show", "Example Show", "Late News"])
        let show = shows[1]
        #expect(show.program.start == Self.eight)
        #expect(show.program.episodeTitle == "The Second One")
        #expect(show.summary == "Things happen & get resolved.")
        #expect(show.episodeLabel == "S2 E12")
        #expect(show.isNew)
        // 14:00 at -0700 is 21:00 UTC.
        #expect(shows[2].program.start == Self.eight.addingTimeInterval(3600))
        #expect(!shows[2].isNew)
        // Times without seconds or an offset are UTC; a programme that ends before it starts is dropped.
        #expect(guide.programmes["cable.example"]?.map(\.program.title) == ["Headlines"])
    }

    @Test func onlyProgrammesInTheTimeAskedForAreKept() throws {
        let guide = try XMLTVGuide(data: Self.sample, lineup: Self.lineup, from: Self.eight,
                                   to: Self.eight.addingTimeInterval(24 * 3600))
        #expect(guide.programmes["kddd.example"]?.map(\.program.title) == ["Example Show", "Late News"])
        #expect(guide.programmes["weee.example"]?.map(\.program.title) == ["Station News"])
        #expect(guide.programmeCount == 5)
    }

    @Test func aWindowListsTheMatchedTunerChannels() throws {
        let guide = try XMLTVGuide(data: Self.sample, lineup: Self.lineup)
        let window = guide.window(from: Self.eight, to: Self.eight.addingTimeInterval(1800))
        #expect(window.listings.compactMap(\.channel) == ["9.1", "12.1", "30.1", "702"].map(Self.key))
        let listing = try #require(window.listing(for: ChannelKey(source: "antenna", guideNumber: "9.1")))
        #expect(listing.airings.map(\.program.title) == ["Example Show"])
        #expect(window.listing(for: Self.key("12.1"))?.airings.map(\.program.title) == ["Station News"])
    }

    @Test func aGuideSurvivesBeingSaved() throws {
        let guide = try XMLTVGuide(data: Self.sample, lineup: Self.lineup)
        let saved = try JSONEncoder().encode(guide)
        #expect(try JSONDecoder().decode(XMLTVGuide.self, from: saved) == guide)
    }

    @Test(arguments: ["sample.xml", "sample.xml.gz", "members.xml.gz"])
    func filesReadTheSameGzippedOrNot(_ name: String) throws {
        let fromFile = try XMLTVGuide(contentsOf: Self.fixture(name), lineup: Self.lineup)
        #expect(fromFile == (try XMLTVGuide(data: Self.sample, lineup: Self.lineup)))
    }

    @Test func timesTakeShortFormsAndOffsets() {
        #expect(XMLTVGuide.date("20261121200000 +0000") == Self.eight)
        #expect(XMLTVGuide.date("20261121200000") == Self.eight)
        #expect(XMLTVGuide.date("202611212000") == Self.eight)
        #expect(XMLTVGuide.date("20261122013000 +0530") == Self.eight)
        #expect(XMLTVGuide.date("soon") == nil)
        #expect(XMLTVGuide.date("") == nil)
    }

    @Test func somethingThatIsNotXMLTVIsRefused() {
        for text in ["<html><body/></html>", "{\"tv\": 1}", ""] {
            #expect(throws: RemoteDocumentError.self) {
                _ = try XMLTVGuide(data: Data(text.utf8), lineup: Self.lineup)
            }
        }
    }
}
