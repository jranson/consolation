//
//  GuideSweepTests.swift
//  ConsolationTests
//
//  The over-the-air guide on by default: when a channel is due a sweep, and what was read surviving a relaunch.
//  Nothing is tuned: the keeper writes to a temporary file.
//

import Foundation
import HTTPMPEG2Kit
import MediaSourceKit
import Testing
@testable import Consolation

@MainActor
@Suite("Guide sweeps", .timeLimit(.minutes(1)))
struct GuideSweepTests {
    static let now = Date(timeIntervalSince1970: 1_795_291_200)

    @Test func sweepsAreOnByDefault() {
        let defaults = TestDefaults.make()
        #expect(PlaybackPreferences(defaults: defaults).sweepsForGuide)
        PlaybackPreferences(defaults: defaults).sweepsForGuide = false
        #expect(!PlaybackPreferences(defaults: defaults).sweepsForGuide)
    }

    @Test func aChannelIsDueWhenWhatIsKnownRunsOutWithinEightHours() {
        #expect(GuideSweepScheduler.isDue(knownUntil: nil, now: Self.now))
        #expect(GuideSweepScheduler.isDue(knownUntil: Self.now.addingTimeInterval(7 * 3600), now: Self.now))
        #expect(!GuideSweepScheduler.isDue(knownUntil: Self.now.addingTimeInterval(9 * 3600), now: Self.now))
    }

    @Test func whatWasReadOverTheAirIsKeptForTheNextLaunch() async throws {
        let file = URL.temporaryDirectory.appending(path: "GuideSweepTests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let key = ChannelKey(source: "Antenna", guideNumber: "9.1")
        let start = Date.now
        let airing = GuideAiring(id: "psip-1", program: ChannelGuide.Programme(title: "Evening News", start: start,
                                                                                end: start.addingTimeInterval(3600)))
        let collector = BroadcastGuideCollector()
        await collector.restore([GuideListing(channel: key, airings: [airing])], endingAfter: .distantPast)
        let sweeper = Self.sweeper()
        await sweeper.remember(["device|605000000": start.addingTimeInterval(-600)])
        let keeper = BroadcastGuideKeeper(collector: collector, sweeper: sweeper, file: file)
        keeper.changed()
        await keeper.waitForSave()

        let next = BroadcastGuideKeeper(collector: BroadcastGuideCollector(), sweeper: Self.sweeper(), file: file)
        await next.restore()
        let window = await next.collector.window(from: start, to: start.addingTimeInterval(1800))
        #expect(window.listing(for: key)?.airings.map(\.program.title) == ["Evening News"])
        // The station group visited ten minutes ago isn't visited again.
        #expect(await Array(next.sweeper.visits().keys) == ["device|605000000"])
    }

    @Test func aFileFromBeforeVisitsWereKeptStillLoads() async throws {
        let file = URL.temporaryDirectory.appending(path: "GuideSweepTests-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"version":1,"listings":[]}"#.utf8).write(to: file)
        let keeper = BroadcastGuideKeeper(collector: BroadcastGuideCollector(), sweeper: Self.sweeper(), file: file)
        await keeper.restore()
        #expect(await keeper.sweeper.visits().isEmpty)
    }

    /// A sweeper that never tunes anything (without a status reader, the broker counts no tuner free).
    static func sweeper() -> BroadcastGuideSweeper {
        BroadcastGuideSweeper(broker: TunerBroker())
    }
}
