//
//  PlayingProgramTests.swift
//  ConsolationTests
//
//  Which program the picture on screen belongs to: the stream's own markers first (Bullpen's program class over
//  others), then the guide, then the Record menu's program, each only when it covers the playing moment.
//

import Foundation
import MediaSourceKit
import PlaybackKit
import Testing
@testable import Consolation

@MainActor
struct PlayingProgramTests {
    static let eight = Date(timeIntervalSince1970: 1_795_291_200)

    static func programme(_ title: String, _ from: Double, _ until: Double) -> ChannelGuide.Programme {
        ChannelGuide.Programme(title: title, start: eight.addingTimeInterval(from * 60),
                               end: eight.addingTimeInterval(until * 60))
    }

    static func range(_ title: String, _ from: Double, _ minutes: Double,
                      rangeClass: String = BullpenVocabulary.programClass) -> PlaybackDateRange {
        PlaybackDateRange(id: title, rangeClass: rangeClass, start: eight.addingTimeInterval(from * 60),
                          attributes: ["X-TITLE": title, "DURATION": String(minutes * 60)])
    }

    static let guide = GuideAiring(id: "guide", program: programme("Guide Show", 0, 60))
    static let menu = programme("Menu Show", 60, 120)

    static func pick(at minutes: Double, ranges: [PlaybackDateRange] = [],
                     guide: GuideAiring? = guide) -> (String, PlayingProgram.Origin)? {
        PlayingProgram.program(at: eight.addingTimeInterval(minutes * 60), ranges: ranges, guide: guide,
                               recorder: menu).map { ($0.program.title, $0.origin) }
    }

    @Test func theStreamsMarkersComeFirst() {
        let ranges = [Self.range("Stream Show", 0, 30), Self.range("Advert", 10, 1, rangeClass: "com.example.ad")]
        #expect(Self.pick(at: 10.5, ranges: ranges).map(\.0) == "Stream Show")
        #expect(Self.pick(at: 10.5, ranges: ranges).map(\.1) == .stream)
        // Without Bullpen's class, any titled range will do.
        let other = [Self.range("Other", 0, 30, rangeClass: "com.example.program")]
        #expect(Self.pick(at: 5, ranges: other).map(\.0) == "Other")
    }

    @Test func theGuideThenTheRecordMenuCoverWhatTheStreamDoesNot() {
        let ranges = [Self.range("Stream Show", 0, 30)]
        // Rewound to 20 minutes in: the stream's range. Later: the guide's.
        #expect(Self.pick(at: 20, ranges: ranges).map(\.1) == .stream)
        #expect(Self.pick(at: 45, ranges: ranges).map(\.0) == "Guide Show")
        #expect(Self.pick(at: 75, ranges: ranges).map(\.1) == .recorder)
        #expect(Self.pick(at: 75, ranges: ranges, guide: nil).map(\.0) == "Menu Show")
        #expect(Self.pick(at: 130) == nil)
    }
}
