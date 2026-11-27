//
//  LogoWatchWatching.swift
//  Consolation
//
//  Logo Watch while something plays: every tile whose channel or stream has a watch that is on is watched, whether
//  or not it is the one that sounds, a few kilobytes of luma twice a second each. So a tile in a break stays silent
//  when multi-view's audio moves to it, with no burst of sound while the watch catches up, and a tile that isn't
//  decoded for a while (the mini player decodes only the one that sounds) keeps the state it had. The sound fades
//  through the engine's `automaticGain`, so the user's own mute and volume stay as they were.
//

import CoreMedia
import Foundation
import Observation
import PlaybackKit
import PlayerKit

/// One tile's watch.
final class LogoWatchRun {
    let target: LogoWatchController.Target
    var watcher: LogoWatcher
    weak var engine: (any PlaybackEngine)?
    var task: Task<Void, Never>?
    var fade: Task<Void, Never>?

    init(target: LogoWatchController.Target, engine: any PlaybackEngine) {
        self.target = target
        self.engine = engine
        watcher = LogoWatcher(templates: target.templates)
    }
}

extension LogoWatchController {
    /// What is watched in a tile.
    struct Target: Equatable {
        var tile: TileID
        var engine: ObjectIdentifier
        var templates: [LogoTemplate]
    }

    /// Logo Watch has the sound off in the tile that sounds.
    var isMuting: Bool {
        session.multiView.audibleTile.map(mutedTiles.contains) ?? false
    }

    /// The tiles to watch: those whose item has a watch that is on, with a logo checked.
    private var targets: [Target] {
        session.multiView.tiles.compactMap { tile in
            guard let saved = store.watch(for: LogoWatchStore.key(for: tile.item)), saved.isEnabled,
                  tile.engine is any FrameTapping else { return nil }
            let templates = saved.activeTemplates
            return templates.isEmpty ? nil : Target(tile: tile.id, engine: ObjectIdentifier(tile.engine),
                                                    templates: templates)
        }
    }

    /// Follows the player until the app ends: the watches follow the tiles and what is saved for them.
    func start() {
        guard follower == nil else { return }
        session.muteOverride = { [weak self] in self?.overrideMute() ?? false }
        #if os(tvOS)
        // The remote's Play/Pause uses the box while it is drawn; it must not pause what plays behind it.
        session.playPauseTaker = { [weak self] in self?.takesPlayPause() ?? false }
        #endif
        follower = Task { [weak self] in
            guard let self else { return }
            var last: [Target]?
            for await now in Observations({ self.targets }) where now != last {
                last = now
                self.watch(now)
            }
        }
    }

    /// Keeps the watches that still apply (with their state), ends the others and starts the new ones.
    private func watch(_ targets: [Target]) {
        for (tile, run) in running where !targets.contains(run.target) {
            run.task?.cancel()
            setMuting(false, in: run, isFaded: false)
            running[tile] = nil
        }
        for target in targets where running[target.tile] == nil {
            guard let tile = session.multiView.tile(target.tile),
                  let tapping = tile.engine as? any FrameTapping else { continue }
            let run = LogoWatchRun(target: target, engine: tile.engine)
            running[target.tile] = run
            let samples = tapping.frameTap(run.watcher.request)
            run.task = Task { [weak self, weak run] in
                for await sample in samples {
                    guard !Task.isCancelled, let self, let run else { return }
                    let event = run.watcher.ingest(sample)
                    if PlaybackHealthTrace.isEnabled { Self.trace(run, at: sample.presentationTime.seconds) }
                    self.apply(event, to: run)
                }
            }
        }
    }

    /// `TRACE=health`: what each picture said about each logo ("contrast/threshold over background, shown"), for
    /// tuning against a real broadcast.
    private static func trace(_ run: LogoWatchRun, at time: Double) {
        let logos = zip(zip(run.watcher.readings, run.watcher.shown), run.watcher.templates).map { read, template in
            let shown = read.1.map { $0 ? "shown" : "gone" } ?? "unknown"
            return String(format: "%.2f/%.2f over %.2f %@", read.0.contrast, template.threshold,
                          read.0.background, shown)
        }
        print(String(format: "logowatch %.1fs ", time) + logos.joined(separator: ", ")
              + (run.watcher.isMuted ? " MUTED" : ""))
    }

    private func apply(_ event: LogoWatchMachine.Event?, to run: LogoWatchRun) {
        switch event {
        case .muted:
            setMuting(true, in: run, isFaded: true)
        case .unmuted:
            setMuting(false, in: run, isFaded: true)
        case .longestMuteReached:
            setMuting(false, in: run, isFaded: true)
            if run.target.tile == session.multiView.audibleTile {
                session.showNotice(String(localized: "The logo hasn't come back, so sound is back on."))
            }
        case nil:
            break
        }
    }

    /// The user's Mute while Logo Watch has the sound off: the sound comes back, and the watch stands down until
    /// this break is over. Returns false when Logo Watch isn't muting (Mute then means the user's own mute).
    func overrideMute() -> Bool {
        guard let tile = session.multiView.audibleTile, mutedTiles.contains(tile), let run = running[tile]
        else { return false }
        _ = run.watcher.override()
        setMuting(false, in: run, isFaded: true)
        return true
    }

    private func setMuting(_ muting: Bool, in run: LogoWatchRun, isFaded: Bool) {
        if muting != mutedTiles.contains(run.target.tile) {
            if muting { mutedTiles.insert(run.target.tile) } else { mutedTiles.remove(run.target.tile) }
        }
        run.fade?.cancel()
        guard let engine = run.engine else { return }
        let goal: Float = muting ? 0 : 1
        guard isFaded, engine.automaticGain != goal else {
            engine.automaticGain = goal
            return
        }
        let from = engine.automaticGain
        run.fade = Task { [weak engine] in
            for step in 1...Self.fadeSteps {
                try? await Task.sleep(for: Self.fade / Self.fadeSteps)
                guard !Task.isCancelled, let engine else { return }
                engine.automaticGain = from + (goal - from) * Float(step) / Float(Self.fadeSteps)
            }
        }
    }
}
