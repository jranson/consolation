//
//  GuideSweepScheduler.swift
//  Consolation
//
//  When Live TV reads the guide over the air (Settings › Live TV › Read the guide over the air, on by default): while
//  the app is open and nothing plays, every 15 minutes it looks for Live TV's channels whose known programmes run out
//  within eight hours and has `BroadcastGuideSweeper` visit their station groups, tuners permitting (two free beyond
//  the reserve; a refusal waits ten minutes). A station group is visited at most every three hours, across launches
//  too (`BroadcastGuideKeeper` keeps the visits), since some stations send fewer than eight hours. Playing something, leaving the app or turning the setting off ends the
//  visit under way and frees its tuner.
//
//  With a library server or an XMLTV address, nothing is swept until Live TV has read the guide once, so channels
//  those already list aren't tuned for nothing. Sweeps never run in the background: they need a tuner for about 20
//  seconds per station group, longer than the system gives a suspended app.
//

import Foundation
import HTTPMPEG2Kit
import MediaSourceKit
import Observation

@Observable
final class GuideSweepScheduler {
    static let checkInterval: Duration = .seconds(15 * 60)
    static let retryInterval: Duration = .seconds(10 * 60)
    /// After launch, or after something changed, before the first look: lets the app settle and the guide be read.
    static let startDelay: Duration = .seconds(10)
    /// A channel is swept when what is known about it ends sooner than this from now.
    static let wantedAhead: TimeInterval = 8 * 3600

    /// The app is in front (any scene not in the background).
    var isAppActive = true

    /// What decides whether sweeps may run, and over which channels.
    nonisolated struct Conditions: Equatable, Sendable {
        var mayRun = false
        var channels: [String] = []
    }

    @ObservationIgnored private let preferences: PlaybackPreferences
    @ObservationIgnored private let session: PlayerSession
    @ObservationIgnored private let liveTV: LiveTVModel
    @ObservationIgnored private let guide: GuideModel
    @ObservationIgnored private let needsGuideFirst: () -> Bool
    @ObservationIgnored private let hasTuners: () -> Bool
    @ObservationIgnored private let keeper: BroadcastGuideKeeper
    @ObservationIgnored private var follower: Task<Void, Never>?
    @ObservationIgnored private var worker: Task<Void, Never>?

    /// - Parameters:
    ///   - keeper: the over-the-air guide's collector and sweeper, and where both are kept across launches.
    ///   - needsGuideFirst: a library server or an XMLTV address may list the channels already.
    ///   - hasTuners: a tuner is configured.
    init(preferences: PlaybackPreferences, session: PlayerSession, liveTV: LiveTVModel, guide: GuideModel,
         keeper: BroadcastGuideKeeper, needsGuideFirst: @escaping () -> Bool, hasTuners: @escaping () -> Bool) {
        self.preferences = preferences
        self.session = session
        self.liveTV = liveTV
        self.guide = guide
        self.keeper = keeper
        self.needsGuideFirst = needsGuideFirst
        self.hasTuners = hasTuners
    }

    var conditions: Conditions {
        guard preferences.sweepsForGuide, !session.isActive, isAppActive, hasTuners(),
              !needsGuideFirst() || guide.windowStart != nil else { return Conditions() }
        return Conditions(mayRun: true, channels: liveTV.visibleChannels.map(\.key))
    }

    /// Follows the conditions until the app ends: each change ends the sweep under way and, when sweeps may run,
    /// starts looking again.
    func start() {
        #if DEBUG
        if GuideModel.usesStandIn { return }
        #endif
        guard follower == nil else { return }
        follower = Task { [weak self] in
            guard let self else { return }
            var last: Conditions?
            for await now in Observations({ self.conditions }) where now != last {
                last = now
                worker?.cancel()
                worker = now.mayRun ? Task { await self.work() } : nil
            }
        }
    }

    private func work() async {
        try? await Task.sleep(for: Self.startDelay)
        while !Task.isCancelled {
            // Live TV's channels, when its pane hasn't read them yet (a lineup request, no tuning).
            if liveTV.channels.isEmpty { liveTV.refresh() }
            let targets = await dueTargets(at: .now)
            var wait = Self.checkInterval
            if !targets.isEmpty {
                let visited: Int
                switch await keeper.sweeper.sweep(targets) {
                case .finished(let count):
                    visited = count
                case .deferred(let count):
                    visited = count
                    wait = Self.retryInterval
                }
                // Keeps the visits even when they brought nothing new.
                if visited > 0 { keeper.changed() }
            }
            try? await Task.sleep(for: wait)
        }
    }

    /// The channels shown whose programmes run out soon, as sweep targets.
    private func dueTargets(at now: Date) async -> [BroadcastGuideSweeper.Target] {
        let onAir = await keeper.collector.coverage()
        return liveTV.visibleChannels.filter { channel in
            guard !channel.isATSC3, !channel.isProtected else { return false }
            let ends = [guide.listing(for: channel)?.airings.last?.program.end, onAir[channel.key.lowercased()]]
            return Self.isDue(knownUntil: ends.compactMap(\.self).max(), now: now)
        }.compactMap { channel in
            ChannelKey(stringValue: channel.key).map {
                BroadcastGuideSweeper.Target(channel: $0, routes: channel.routes)
            }
        }
    }

    /// Due when nothing is known, or what is known ends within `wantedAhead`.
    static func isDue(knownUntil end: Date?, now: Date) -> Bool {
        guard let end else { return true }
        return end.timeIntervalSince(now) < wantedAhead
    }
}
