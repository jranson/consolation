//
//  LogoWatchController.swift
//  Consolation
//
//  Logo Watch in the player: muting while a logo is gone (a break) or while one shows. The controls' More menu
//  starts it two ways. "Auto-detect Logos for Muting" reads whole pictures of the target tile for 10 to 30 seconds,
//  off the main actor, then offers the logos it found (`LogoWatchPicker`). "Mark a Logo by Hand" shows the picture
//  frozen, with a box to put around the logo (LogoWatchFramer.swift) and the stream going on in a small window
//  beside it, and learns what holds still inside the box, reading pictures while it is drawn; the detector's own search for logos has no part in it, and the logos it found before
//  make way for the ones marked by hand. What is chosen is saved for the channel or stream (`LogoWatchStore`), can be changed
//  later without reading anything again (`edit()`), and is watched from then on in every tile that plays it (see
//  LogoWatchWatching.swift). Everything happens on the device.
//

import CoreGraphics
import Foundation
import Observation
import os
import PlaybackKit
import PlayerKit

/// What the picker shows: the logos, which start checked, and when the watch mutes now (if it has an answer).
nonisolated struct LogoSelection: Equatable, Sendable {
    var choices: [LogoChoice]
    var chosen: Set<UUID>
    var polarity: LogoTemplate.Polarity?
    /// Changing a saved watch, rather than choosing among logos just found.
    var isEdit = false
    /// The logos marked by hand.
    var drawn: Set<UUID> = []
    /// A logo was just marked by hand: the picker shows it (with any marked before), not a search's findings.
    var isManual = false
}

@Observable
final class LogoWatchController {
    enum Phase: Equatable {
        case idle
        /// The box is being drawn (pictures are read meanwhile).
        case framing
        /// Reading pictures; 0...1.
        case detecting(progress: Double)
        /// The picker is up.
        case choosing(LogoSelection)
        /// Nothing steady was on screen, or in the box.
        case nothingFound
    }

    /// How long the detector may run before it settles for what it has (it wants 10 to 30 s of pictures).
    static let detectionLimit: Duration = .seconds(45)
    static let fade: Duration = .milliseconds(250)
    static let fadeSteps = 10
    /// The box's sheet must be gone before the picker's comes up.
    static let handOver: Duration = .milliseconds(700)
    /// How soon a picture is asked for again when none could be had for the box yet.
    static let pictureInterval: Duration = .milliseconds(300)

    let store: LogoWatchStore
    private(set) var phase = Phase.idle
    /// The picture the box is drawn over: the one that showed when "Mark a Logo by Hand" was chosen, frozen.
    private(set) var framePicture: CGImage?
    /// The box being drawn, and what Apple TV's arrows do to it.
    var box = LogoBox()
    var boxMode = LogoBox.Mode.move
    /// The last detection was for a box drawn by hand ("Try Again" repeats it).
    private(set) var isManual = false
    /// The tiles Logo Watch has the sound off in.
    var mutedTiles: Set<TileID> = []

    @ObservationIgnored let session: PlayerSession
    @ObservationIgnored var follower: Task<Void, Never>?
    @ObservationIgnored var running: [TileID: LogoWatchRun] = [:]
    @ObservationIgnored private var detection: Task<Void, Never>?
    @ObservationIgnored private var pictures: Task<Void, Never>?
    @ObservationIgnored private var boxInput: AsyncStream<CGRect>.Continuation?
    /// Set once the box is drawn: the reading may then end as soon as it has the fewest pictures it needs.
    @ObservationIgnored private var boxDrawn: OSAllocatedUnfairLock<Bool>?
    @ObservationIgnored private var progress = 0.0
    /// What the detection or the picker is for.
    @ObservationIgnored private var detectingKey: String?
    /// When the box was last used or closed.
    @ObservationIgnored private var framingEnded: ContinuousClock.Instant?
    /// How long after the box a Play/Pause still belongs to it (the same press can arrive twice: as a button and
    /// as the system's remote command).
    static let playPauseGrace: Duration = .seconds(1)

    init(session: PlayerSession, store: LogoWatchStore = LogoWatchStore()) {
        self.session = session
        self.store = store
    }

    // MARK: - The More menu

    /// The target tile's item can be read for logos.
    var canDetect: Bool {
        #if DEBUG
        if Self.usesStandIn { return session.item != nil }
        #endif
        return session.engine is any FrameTapping
    }

    private var targetKey: String? {
        session.targetTile.map { LogoWatchStore.key(for: $0.item) }
    }

    /// The target tile's item has logos saved (its watch may be off).
    var hasSavedWatch: Bool { store.watch(for: targetKey) != nil }

    var isEnabled: Bool { store.watch(for: targetKey)?.isEnabled == true }

    func setEnabled(_ isEnabled: Bool) {
        guard let targetKey else { return }
        store.setEnabled(isEnabled, for: targetKey)
    }

    /// Forgets the target tile's logos, to start over: its watch ends, and the sound comes back if it was off.
    func removeWatch() {
        guard let targetKey else { return }
        cancelDetection()
        store.remove(targetKey)
    }

    // MARK: - Detecting

    /// Reads the target tile's pictures until the detector has enough, then offers what it found.
    func detect() { begin(isManual: false) }

    /// Shows the box to draw around a logo, reading pictures meanwhile; `useBox` then learns what is in it.
    func drawBox() { begin(isManual: true) }

    /// "Try Again", the way the last one was started.
    func retry() { begin(isManual: isManual) }

    private func begin(isManual: Bool) {
        cancelDetection()
        guard let tile = session.targetTile else { return }
        let key = LogoWatchStore.key(for: tile.item)
        detectingKey = key
        self.isManual = isManual
        box = LogoBox()
        boxMode = .move
        // The player's controls stay out of the frozen picture.
        if isManual { session.hideControls() }
        phase = isManual ? .framing : .detecting(progress: 0)
        #if DEBUG
        if Self.usesStandIn {
            if !isManual { offer(LogoChoice.standIns, frame: nil, for: key) }
            return
        }
        #endif
        guard let tapping = tile.engine as? any FrameTapping else {
            phase = .nothingFound
            return
        }
        let (boxes, input) = AsyncStream<CGRect>.makeStream()
        boxInput = isManual ? input : nil
        let drawn = isManual ? OSAllocatedUnfairLock(initialState: false) : nil
        boxDrawn = drawn
        if isManual { freezePicture(of: tapping) }
        let samples = tapping.frameTap(LogoDetector.request)
        detection = Task { [weak self] in
            let report: @Sendable (Double) async -> Void = { [weak self] progress in
                await self?.detected(progress, for: key)
            }
            let reader = Task { await Self.read(samples, boxDrawn: drawn, progress: report) }
            // The limit ends the reading; what was read by then still counts.
            let limit = Task {
                guard (try? await Task.sleep(for: Self.detectionLimit)) != nil else { return }
                reader.cancel()
            }
            let detector = await withTaskCancellationHandler {
                await reader.value
            } onCancel: {
                reader.cancel()
            }
            limit.cancel()
            var box: CGRect?
            if isManual {
                for await drawn in boxes {
                    box = drawn
                    break
                }
                try? await Task.sleep(for: Self.handOver)
                guard box != nil else { return }
            }
            guard !Task.isCancelled else { return }
            let candidates = await Self.candidates(of: detector, in: box)
            let frame = await Self.image(of: tapping)
            guard !Task.isCancelled else { return }
            self?.offer(candidates.map { LogoChoice(candidate: $0, frame: frame) }, frame: frame, for: key)
        }
    }

    /// Apple TV's Play/Pause, from wherever it arrives: true when it was for the box (which it uses) and not for
    /// the player.
    func takesPlayPause() -> Bool {
        if phase == .framing {
            useBox(box.inPicture)
            return true
        }
        guard let framingEnded else { return false }
        return ContinuousClock.now - framingEnded < Self.playPauseGrace
    }

    /// The box is drawn (0...1 of the picture): what holds still inside it becomes the logo, once enough pictures
    /// are in.
    func useBox(_ box: CGRect) {
        guard phase == .framing else { return }
        framingEnded = .now
        pictures?.cancel()
        framePicture = nil
        phase = .detecting(progress: progress)
        #if DEBUG
        if Self.usesStandIn {
            let key = detectingKey
            detection = Task { [weak self] in
                guard (try? await Task.sleep(for: Self.handOver)) != nil, let key else { return }
                self?.offer(Array(LogoChoice.standIns.prefix(1)), frame: nil, for: key)
            }
            return
        }
        #endif
        boxDrawn?.withLock { $0 = true }
        boxInput?.yield(box)
        boxInput?.finish()
    }

    private func detected(_ progress: Double, for key: String?) {
        guard detectingKey == key else { return }
        self.progress = progress
        if case .detecting = phase { phase = .detecting(progress: progress) }
    }

    /// Shows the picker for what was found. A logo drawn by hand joins the ones already saved.
    private func offer(_ found: [LogoChoice], frame: CGImage?, for key: String) {
        guard detectingKey == key else { return }
        guard let first = found.first else {
            phase = .nothingFound
            return
        }
        guard isManual else {
            phase = .choosing(LogoSelection(choices: found, chosen: [first.id]))
            return
        }
        // Marked by hand: with the logos marked before, and none the detector found.
        let saved = store.watch(for: key)
        let kept = (saved?.templates ?? []).filter { saved?.drawn?.contains($0.id) == true }
        let chosen = Set(kept.map(\.id)).subtracting(saved?.inactive ?? []).union(found.map(\.id))
        let choices = found + kept.map { LogoChoice(template: $0, frame: frame) }
        phase = .choosing(LogoSelection(choices: choices, chosen: chosen, polarity: saved?.polarity,
                                        drawn: Set(choices.map(\.id)), isManual: true))
    }

    /// Shows the picker for the saved watch: its logos can be checked and unchecked, and its muting turned around,
    /// with nothing read again.
    func edit() {
        cancelDetection()
        guard let tile = session.targetTile else { return }
        let key = LogoWatchStore.key(for: tile.item)
        guard let saved = store.watch(for: key) else { return }
        detectingKey = key
        let engine = tile.engine as? any FrameTapping
        detection = Task { [weak self] in
            // A picture of what is in each logo's box now; without one, the outline of its edges.
            let frame = await Self.image(of: engine)
            guard !Task.isCancelled, let self, self.detectingKey == key else { return }
            let choices = saved.templates.map { LogoChoice(template: $0, frame: frame) }
            self.phase = .choosing(LogoSelection(choices: choices, chosen: Set(saved.activeTemplates.map(\.id)),
                                                 polarity: saved.polarity, isEdit: true,
                                                 drawn: saved.drawn ?? []))
        }
    }

    /// Ends a detection or closes the box or the picker, saving nothing.
    func cancelDetection() {
        detection?.cancel()
        detection = nil
        pictures?.cancel()
        pictures = nil
        boxInput?.finish()
        boxInput = nil
        boxDrawn = nil
        framePicture = nil
        detectingKey = nil
        progress = 0
        if phase == .framing { framingEnded = .now }
        phase = .idle
    }

    /// Saves the picker's logos, the checked ones to watch for, and starts watching.
    func choose(_ chosen: Set<UUID>, polarity: LogoTemplate.Polarity) {
        guard case .choosing(let selection) = phase, let key = detectingKey else { return }
        let templates = selection.choices.map {
            var template = $0.template
            template.polarity = polarity
            return template
        }
        let ids = Set(templates.map(\.id))
        cancelDetection()
        guard !chosen.isDisjoint(with: ids) else { return }
        store.save(templates, inactive: ids.subtracting(chosen), drawn: selection.drawn.intersection(ids), for: key)
    }

    /// Takes the picture the box is drawn over, once: it stays as it is until the box is used or closed.
    private func freezePicture(of engine: any FrameTapping) {
        pictures = Task { [weak self] in
            while !Task.isCancelled {
                let picture = await Self.image(of: engine)
                guard !Task.isCancelled, let self, self.phase == .framing else { return }
                if let picture {
                    self.framePicture = picture
                    return
                }
                try? await Task.sleep(for: Self.pictureInterval)
            }
        }
    }

    /// Feeds whole pictures to a detector until it has enough or the stream of them ends. With a box drawn
    /// (`boxDrawn` set), the fewest pictures are enough: nothing has to be told apart from the rest of the screen.
    @concurrent
    private nonisolated static func read(_ samples: AsyncStream<FrameTapSample>,
                                         boxDrawn: OSAllocatedUnfairLock<Bool>?,
                                         progress: @Sendable (Double) async -> Void) async -> LogoDetector {
        var detector = LogoDetector()
        let fewest = detector.settings.minimumSamples
        for await sample in samples {
            detector.add(sample)
            let hasBox = boxDrawn?.withLock { $0 } == true
            let isEnough = detector.isComplete || (hasBox && detector.sampleCount >= fewest)
            await progress(hasBox ? min(1, Double(detector.sampleCount) / Double(max(1, fewest))) : detector.progress)
            if isEnough || Task.isCancelled { break }
        }
        return detector
    }

    /// The logos the detector found, or the one in `box`.
    @concurrent
    private nonisolated static func candidates(of detector: LogoDetector, in box: CGRect?) async -> [LogoCandidate] {
        guard let box else { return detector.candidates() }
        return detector.candidate(in: box).map { [$0] } ?? []
    }

    private static func image(of engine: (any FrameTapping)?) async -> CGImage? {
        guard let buffer = await engine?.latestFrame() else { return nil }
        return LogoChoice.image(of: buffer)
    }

    #if DEBUG
    /// `-ConsolationTestLogoWatch YES` (UI tests): detecting offers made-up logos at once, with no stream read.
    static var usesStandIn: Bool { UserDefaults.standard.bool(forKey: "ConsolationTestLogoWatch") }
    #endif
}
