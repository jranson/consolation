import Foundation
import HTTPMPEG2Kit
import Testing
@testable import MediaSourceKit

/// Guide sweeps against a fake tuner: one visit per multiplex, only with tuners to spare, and not again within the
/// interval. Nothing leaves the process.
@Suite("Broadcast guide sweeper", .timeLimit(.minutes(1)))
struct BroadcastGuideSweeperTests {
    static func target(_ number: String, frequency: Int?, program: Int? = 1, isATSC3: Bool = false)
        -> BroadcastGuideSweeper.Target {
        let url = URL(string: "http://192.0.2.10:5004/auto/v\(number)")!
        return .init(channel: ChannelKey(source: "Antenna", guideNumber: number),
                     routes: [DeviceChannelRef(deviceID: TunerDeviceID(rawValue: "10AA0001"), url: url,
                                               frequency: frequency, programNumber: program, isATSC3: isATSC3)])
    }

    static let targets = [
        target("9.1", frequency: 605_000_000, program: 3),
        target("9.2", frequency: 605_000_000, program: 4),
        target("20.1", frequency: 509_000_000),
        target("109.1", frequency: 533_000_000, isATSC3: true),
        target("31.1", frequency: nil)
    ]

    /// Waits until the fake tuner has been asked `count` times.
    static func waitForUpstreams(_ count: Int, on tuner: FakeTuner) async throws {
        for _ in 0..<200 where tuner.upstreams.count < count {
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func oneTargetPerMultiplexAndOnlyChannelsThatCanShareOne() {
        let list = BroadcastGuideSweeper.multiplexes(of: Self.targets)
        #expect(list.map(\.target.channel.guideNumber) == ["9.1", "20.1"])
    }

    @Test func aPassVisitsEachMultiplexOnceAndTheCollectorReadsIt() async throws {
        let tuner = FakeTuner()
        let broker = tuner.makeSharingBroker(free: [0, 1, 2, 3])
        let collector = BroadcastGuideCollector()
        await broker.setMultiplexObserver { route, bytes in
            Task { await collector.collect(from: bytes, lineupSource: route.channel.source) }
        }
        let sweeper = BroadcastGuideSweeper(broker: broker, dwell: .milliseconds(150))
        let pass = Task { await sweeper.sweep(Self.targets) }
        try await Self.waitForUpstreams(1, on: tuner)
        // The first multiplex visited is 9.1's: it carries the fixture's guide.
        tuner.upstreams[0].send(try BroadcastGuideCollectorTests.multiplex())
        #expect(await pass.value == .finished(visited: 2))
        #expect(tuner.upstreams.map { $0.url.path.hasSuffix("ch605000000") } == [true, false])
        #expect(tuner.upstreams.allSatisfy { $0.url.path.hasPrefix("/tuner") })
        let allCancelled = tuner.upstreams.allSatisfy { $0.isCancelled }
        #expect(allCancelled)

        let start = BroadcastGuideCollectorTests.start
        for _ in 0..<100 {
            if await !collector.window(from: start, to: start.addingTimeInterval(3600)).listings.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let window = await collector.window(from: start, to: start.addingTimeInterval(3600))
        #expect(window.listings.first?.airings.first?.program.title == "Evening News")

        // Visited a moment ago: nothing is due.
        #expect(await sweeper.sweep(Self.targets) == .finished(visited: 0))
        #expect(tuner.upstreams.count == 2)

        // A relaunch handed the visits doesn't tune again either.
        let visits = await sweeper.visits()
        #expect(visits.count == 2)
        let next = BroadcastGuideSweeper(broker: broker, dwell: .milliseconds(150))
        await next.remember(visits)
        #expect(await next.sweep(Self.targets) == .finished(visited: 0))
        #expect(tuner.upstreams.count == 2)
    }

    @Test func onlyVisitsWithinTheIntervalAreRemembered() async {
        let tuner = FakeTuner()
        let sweeper = BroadcastGuideSweeper(broker: tuner.makeSharingBroker(free: [0, 1, 2, 3]),
                                            interval: .seconds(3 * 3600))
        let now = Date.now
        await sweeper.remember(["old": now.addingTimeInterval(-4 * 3600), "recent": now.addingTimeInterval(-3600),
                                "ahead": now.addingTimeInterval(3600)])
        #expect(await Array(sweeper.visits().keys) == ["recent"])
    }

    @Test func withoutTwoFreeTunersNothingIsTuned() async {
        let tuner = FakeTuner()
        let broker = tuner.makeSharingBroker(free: [2])
        let sweeper = BroadcastGuideSweeper(broker: broker, dwell: .milliseconds(50))
        #expect(await sweeper.sweep(Self.targets) == .deferred(visited: 0))
        #expect(tuner.upstreams.isEmpty)
    }

    @Test func cancellingAPassFreesItsTuner() async throws {
        let tuner = FakeTuner()
        let broker = tuner.makeSharingBroker(free: [0, 1, 2, 3])
        let sweeper = BroadcastGuideSweeper(broker: broker, dwell: .seconds(30))
        let pass = Task { await sweeper.sweep(Self.targets) }
        try await Self.waitForUpstreams(1, on: tuner)
        pass.cancel()
        _ = await pass.value
        #expect(tuner.upstreams.count == 1)
        #expect(tuner.upstreams[0].isCancelled)
    }
}
