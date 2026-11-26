import Foundation
import HTTPMPEG2Kit

/// Visits the multiplexes of the channels a guide should cover, one at a time, so `BroadcastGuideCollector` can read
/// their over-the-air guide: each visit tunes the whole multiplex for a short while and lets go.
///
/// Tuners are shared with the household, so a visit happens only when the broker's rule for background work allows
/// it (two tuners free after the reserve), a multiplex is visited at most once per `interval`, and the first refusal
/// ends the pass. The collector gets the bytes through the broker's multiplex observer; this only holds the stream
/// open and discards what it reads.
public actor BroadcastGuideSweeper {
    /// A channel to cover and the devices that carry it.
    public nonisolated struct Target: Hashable, Sendable {
        public var channel: ChannelKey
        public var routes: [DeviceChannelRef]

        public init(channel: ChannelKey, routes: [DeviceChannelRef]) {
            self.channel = channel
            self.routes = routes
        }
    }

    /// How a pass ended.
    public nonisolated enum Outcome: Hashable, Sendable {
        /// Every multiplex due a visit got one (possibly none were due).
        case finished(visited: Int)
        /// A tuner wasn't free for it; `visited` were read before that.
        case deferred(visited: Int)
    }

    private let broker: TunerBroker
    private let dwell: Duration
    private let interval: Duration
    /// When each multiplex was last read, by wall clock so it can be kept across launches (`visits()`).
    private var lastVisit: [String: Date] = [:]
    private var isSweeping = false

    /// - Parameters:
    ///   - dwell: how long one multiplex is read (its event tables repeat within about this long); the device
    ///     ends the stream itself after `TunePurpose.harvestSeconds`.
    ///   - interval: how long a visited multiplex is left alone.
    public init(broker: TunerBroker, dwell: Duration = .seconds(20), interval: Duration = .seconds(3 * 3600)) {
        self.broker = broker
        self.dwell = dwell
        self.interval = interval
    }

    /// One pass over the multiplexes of `targets` that are due. Returns at once when a pass is already running.
    /// Cancelling the task ends the visit under way and frees its tuner.
    @discardableResult
    public func sweep(_ targets: [Target]) async -> Outcome {
        guard !isSweeping else { return .finished(visited: 0) }
        isSweeping = true
        defer { isSweeping = false }
        var visited = 0
        for (name, target) in Self.multiplexes(of: targets) {
            if isRecent(lastVisit[name], now: .now) { continue }
            guard !Task.isCancelled else { break }
            let request = TuneRequest(channel: target.channel, routes: target.routes.filter(\.canShareMultiplex),
                                      purpose: .guideHarvest, prefersMultiplex: true)
            guard let subscription = try? await broker.subscribe(request, slot: .guide) else {
                return .deferred(visited: visited)
            }
            // A program stream carries no guide: nothing to wait for.
            if subscription.route.isMultiplex {
                await drain(subscription)
                lastVisit[name] = .now
                visited += 1
            }
            subscription.cancel()
        }
        return .finished(visited: visited)
    }

    /// The multiplexes visited within `interval`, and when: what an app keeps so a relaunch doesn't visit them again.
    /// The names are opaque (device and frequency).
    public func visits() -> [String: Date] {
        let now = Date.now
        return lastVisit.filter { isRecent($0.value, now: now) }
    }

    /// Visits an earlier launch made (`visits()`), so those multiplexes are left alone for the rest of `interval`.
    /// A later visit already known wins; visits dated in the future (a clock set back) are ignored.
    public func remember(_ visits: [String: Date]) {
        let now = Date.now
        for (name, date) in visits where date <= now && isRecent(date, now: now) {
            lastVisit[name] = max(lastVisit[name] ?? date, date)
        }
    }

    private func isRecent(_ visit: Date?, now: Date) -> Bool {
        guard let visit else { return false }
        let seconds = Double(interval.components.seconds) + Double(interval.components.attoseconds) * 1e-18
        return now.timeIntervalSince(visit) < seconds
    }

    /// Reads and discards until the dwell is over, the stream ends, or the task is cancelled.
    private func drain(_ subscription: ChannelSubscription) async {
        let deadline = ContinuousClock.now + dwell
        let reader = Task {
            do {
                for try await _ in subscription.chunks where ContinuousClock.now < deadline {}
            } catch {
                // The stream broke or the broker took the tuner back: the visit is over.
            }
        }
        let timer = Task {
            try? await Task.sleep(until: deadline)
            subscription.cancel()
        }
        await withTaskCancellationHandler {
            await reader.value
        } onCancel: {
            subscription.cancel()
        }
        timer.cancel()
    }

    /// One target per multiplex (device and frequency), in channel order; channels that can't share a multiplex
    /// (ATSC 3.0, unknown frequency) are left out.
    static func multiplexes(of targets: [Target]) -> [(name: String, target: Target)] {
        var seen: Set<String> = []
        var list: [(String, Target)] = []
        for target in targets.sorted(by: { $0.channel < $1.channel }) {
            guard let route = target.routes.first(where: \.canShareMultiplex), let frequency = route.frequency
            else { continue }
            let name = "\(route.deviceKey)|\(frequency)"
            if seen.insert(name).inserted { list.append((name, target)) }
        }
        return list
    }
}
