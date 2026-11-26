import Foundation
import HTTPMPEG2Kit
import Synchronization
import Testing
@testable import MediaSourceKit

/// The over-the-air guide collector, fed a synthetic multiplex (`psip-multiplex.ts`, written by PlaybackKit's PSIP
/// tests: channels 9.1 and 9.2, two programmes on 9.1 from 2026-11-21 20:00 UTC, one with a description).
@Suite("Broadcast guide collector", .timeLimit(.minutes(1)))
struct BroadcastGuideCollectorTests {
    static let start = Date(timeIntervalSince1970: 1_795_291_200)

    static func multiplex() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "psip-multiplex", withExtension: "ts",
                                                 subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test func aMultiplexBecomesListingsByChannelKey() async throws {
        let collector = BroadcastGuideCollector()
        await collector.collect(try Self.multiplex(), lineupSource: "Antenna")
        let window = await collector.window(from: Self.start, to: Self.start.addingTimeInterval(12 * 3600))
        #expect(window.listings.count == 1)
        let listing = try #require(window.listing(for: ChannelKey(source: "antenna", guideNumber: "9.1")))
        #expect(listing.airings.map(\.program.title) == ["Evening News", "Late Show"])
        #expect(listing.airings[0].summary == "Tonight's headlines.")
        #expect(listing.airings[0].program.end == Self.start.addingTimeInterval(3600))
        // Over-the-air programmes carry no handle to record them.
        #expect(listing.airings[0].recordHandle == nil)
        #expect(listing.item == nil)
    }

    @Test func aWindowKeepsOnlyWhatOverlapsItAndPruningForgetsThePast() async throws {
        let collector = BroadcastGuideCollector()
        await collector.collect(try Self.multiplex(), lineupSource: "Antenna")
        let later = Self.start.addingTimeInterval(3600)
        let window = await collector.window(from: later, to: later.addingTimeInterval(3600))
        #expect(window.listings.first?.airings.map(\.program.title) == ["Late Show"])
        await collector.prune(before: Self.start.addingTimeInterval(2 * 3600))
        let all = await collector.window(from: Self.start, to: Self.start.addingTimeInterval(86_400))
        #expect(all.listings.isEmpty)
    }

    @Test func aStreamIsReadUntilItEndsAndNewProgramsAreReportedOnce() async throws {
        let collector = BroadcastGuideCollector()
        let reports = Mutex(0)
        await collector.setOnChange { reports.withLock { $0 += 1 } }
        let bytes = try Self.multiplex()
        let (stream, sink) = AsyncStream.makeStream(of: Data.self)
        // The tables repeat on air: the same multiplex twice, in small chunks.
        for copy in 0..<2 {
            var index = 0
            while index < bytes.count {
                sink.yield(bytes.subdata(in: index..<min(index + 100, bytes.count)))
                index += 100
            }
            _ = copy
        }
        sink.finish()
        await collector.collect(from: stream, lineupSource: "Antenna")
        #expect(reports.withLock { $0 } == 1)
        let window = await collector.window(from: Self.start, to: Self.start.addingTimeInterval(3600))
        #expect(window.listings.first?.airings.count == 1)
    }

    @Test func whatWasCollectedComesBackAfterARelaunch() async throws {
        let collector = BroadcastGuideCollector()
        await collector.collect(try Self.multiplex(), lineupSource: "Antenna")
        let snapshot = await collector.snapshot()
        let saved = try JSONEncoder().encode(snapshot)
        let coverage = await collector.coverage()
        #expect(coverage == ["tvch:antenna:9.1": try #require(snapshot.first?.airings.last?.program.end)])

        let next = BroadcastGuideCollector()
        let reports = Mutex(0)
        await next.setOnChange { reports.withLock { $0 += 1 } }
        // What ended before the restore is left out.
        await next.restore(try JSONDecoder().decode([GuideListing].self, from: saved),
                           endingAfter: Self.start.addingTimeInterval(3600))
        let window = await next.window(from: Self.start, to: Self.start.addingTimeInterval(12 * 3600))
        #expect(window.listings.first?.airings.map(\.program.title) == ["Late Show"])
        #expect(reports.withLock { $0 } == 1)
        // A channel read since keeps the newer read.
        await collector.restore([GuideListing(channel: ChannelKey(source: "Antenna", guideNumber: "9.1"),
                                              airings: [])], endingAfter: Self.start)
        #expect(await collector.snapshot().first?.airings.count == 2)
    }
}
