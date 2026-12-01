//
//  RecordingController.swift
//  Consolation
//
//  The player's Record menu: while a live channel plays that a server's DVR can record (a Bullpen channel, or a
//  tuner's channel that a Bullpen server also carries), what the server can record on it now, and the presses behind
//  the menu (record this program from its start or from now, record the series, stop, extend, record another airing
//  after a tuner conflict). Each press sends one request with its own idempotency key, retried once with the same
//  key, so a lost reply records once. Nothing is sent without a press.
//
//  The server's event stream (`changed(_:from:)`) says when a recording starts or ends, so the menu, the REC badge
//  and the tiles' red dots follow at once. Without it the options are read again every 30 s.
//

import Foundation
import MediaSourceKit
import Observation

/// The DVR's item for what plays.
struct RecordingTarget: Hashable, Sendable {
    /// The server's live channel.
    var item: MediaItemID
    /// What plays comes straight from a tuner, and the server would record the channel on a tuner of its own.
    var isTunerChannel = false
}

@Observable
final class RecordingController {
    /// Why a press didn't work, for an alert.
    struct Problem: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let message: String
    }

    /// A tuner conflict that has other airings to offer, for the conflict sheet.
    struct Conflict: Identifiable, Equatable {
        let id = UUID()
        let program: String
        let details: RecordingConflict
    }

    /// The server now records the tuner channel being watched: offer its stream, which frees this app's tuner.
    struct HandOff: Identifiable, Equatable {
        /// The recording's ID, so it is offered once.
        let id: String
        let item: MediaItemID
    }

    /// What can be recorded on the playing channel; nil when nothing can (no DVR carries it, no guide data).
    private(set) var options: RecordingOptions?
    /// The recording of the programme on now, while it is scheduled or under way.
    private(set) var recording: RecordingStatus?
    /// A press is being sent.
    private(set) var isSending = false
    /// Apple TV: the long-press menu's Record asked for the choices (`recordChoices()` shows them).
    var choosesFromMenu = false
    /// What plays comes straight from a tuner (the server's own stream of it can replace it).
    private(set) var isTunerChannel = false
    /// The recordings under way, by the server channel they record: the tiles' red dots.
    private(set) var active: [MediaItemID: RecordingStatus] = [:]
    /// Each playing item's server channel, once looked up (by `PlayingItem.id`).
    private(set) var targets: [String: MediaItemID] = [:]
    var problem: Problem?
    var conflict: Conflict?
    var handOff: HandOff?
    /// A short message over the player (a recording failed, another airing was scheduled).
    private(set) var notice: String?

    @ObservationIgnored private var item: MediaItemID?
    @ObservationIgnored private let recorder: Recorder
    @ObservationIgnored private var following: Set<SourceID> = []
    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?
    /// The `follow(_:)` under way.
    @ObservationIgnored private var currentRun: UUID?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    /// The channel whose Record was pressed here, and the recordings already offered for hand-off.
    @ObservationIgnored private var pressedItem: MediaItemID?
    @ObservationIgnored private var offered: Set<String> = []

    static let refreshInterval: Duration = .seconds(30)
    static let extension30: TimeInterval = 30 * 60
    static let noticeDuration: Duration = .seconds(6)

    init(recorder: Recorder) {
        self.recorder = recorder
    }

    var isRecording: Bool { recording?.state == .recording }

    /// The server is recording the channel `playing` shows (a tile's red dot).
    func isRecording(_ playing: PlayingItem) -> Bool {
        targets[playing.id].flatMap { active[$0] } != nil
    }

    // MARK: - Following what plays

    /// Follows the target tile's item while it plays, until cancelled (the item changes).
    func follow(_ playing: PlayingItem?) async {
        reset()
        // A follower that was replaced leaves the next one's state alone (it may end after the next one began).
        let run = UUID()
        currentRun = run
        defer {
            if currentRun == run { reset() }
        }
        guard let playing, let target = await target(of: playing), !Task.isCancelled else { return }
        await select(target.item, fromTuner: target.isTunerChannel)
        while !Task.isCancelled {
            try? await Task.sleep(for: refreshDelay(at: .now))
            if Task.isCancelled { break }
            await refresh()
        }
    }

    /// Looks up a tile's server channel and whether it records now, for its red dot.
    func note(_ playing: PlayingItem) async {
        guard let target = await target(of: playing), let read = await recorder.options(target.item) else { return }
        setActive(read.recording, for: target.item)
    }

    /// The item the menu records, and what its server can record on it.
    func select(_ playing: MediaItemID, fromTuner: Bool = false) async {
        item = playing
        isTunerChannel = fromTuner
        await refresh()
    }

    /// How long until the options are read again: with the server's events, when the programme on now ends (the
    /// next one has its own options); without them, every 30 s.
    func refreshDelay(at date: Date) -> Duration {
        guard let item, following.contains(item.source) else { return Self.refreshInterval }
        guard let end = options?.program.end else { return .seconds(300) }
        return .seconds(min(max(end.timeIntervalSince(date) + 2, 5), 600))
    }

    private func target(of playing: PlayingItem) async -> RecordingTarget? {
        // The recorder decides what can be recorded (a live channel a server carries).
        guard let target = await recorder.target(playing) else { return nil }
        targets[playing.id] = target.item
        return target
    }

    // MARK: - The server's events

    /// A library server said something changed (`SourceRegistry` follows every server's events).
    func changed(_ change: LibraryChange, from source: SourceID) {
        switch change {
        case .following(let isFollowing):
            if isFollowing { following.insert(source) } else { following.remove(source) }
        case let .recording(status, channel, problem):
            if status.state == .recording, let channel {
                active[channel] = status
            } else {
                active = active.filter { $0.value.id != status.id }
            }
            if status.state == .failed || (status.state == .partial && problem != nil) {
                show(Self.failureNotice(status, problem: problem))
            }
            if channel == item || status.id == recording?.id { refreshSoon() }
        case .guide:
            if item?.source == source { refreshSoon() }
        case .library:
            break
        }
    }

    /// One read for a burst of events.
    private func refreshSoon() {
        guard pendingRefresh == nil else { return }
        pendingRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.pendingRefresh = nil
            await self?.refresh()
        }
    }

    // MARK: - Presses

    func record(from start: RecordingStart) async {
        pressedItem = item
        await send { [recorder] item, key in
            self.setRecording(try await recorder.record(item, start, key), for: item)
        }
    }

    func recordSeries() async {
        pressedItem = item
        await send { [recorder] item, key in
            if let made = try await recorder.recordSeries(item, key) { self.setRecording(made, for: item) }
        }
    }

    /// Stops a recording under way, or cancels a scheduled one.
    func stop() async {
        guard let current = recording else { return }
        await send { [recorder] item, key in
            do {
                try await recorder.stop(item, current.id, key)
            } catch RecordingFailure.alreadyFinished {
                // Nothing left to stop.
            }
            self.setRecording(nil, for: item)
        }
    }

    /// Records 30 minutes past the current end.
    func extend() async {
        guard let current = recording, let end = current.end ?? options?.program.end else { return }
        await send { [recorder] item, key in
            let moved = try await recorder.extend(item, current.id, end.addingTimeInterval(Self.extension30), key)
            self.setRecording(moved, for: item)
        }
    }

    /// Records another airing the conflict sheet offered.
    func record(_ alternative: RecordingAlternative) async {
        conflict = nil
        await send { [recorder] item, key in
            _ = try await recorder.recordAlternative(item, alternative.id, key)
            let when = alternative.program.start.formatted(date: .abbreviated, time: .shortened)
            self.show(String(localized: "Set to record \(alternative.program.fullTitle), \(when)."))
        }
    }

    /// The server's own stream of the tuner channel being watched, to play instead (freeing this app's tuner).
    func serverStream() async -> SourceMedia? {
        handOff = nil
        guard let item, isTunerChannel else { return nil }
        return await recorder.stream(item)
    }

    /// One press: a key of its own, one retry with the same key when the request failed outright, then the options
    /// read again.
    private func send(_ request: @escaping (MediaItemID, UUID) async throws -> Void) async {
        guard let item, !isSending else { return }
        isSending = true
        defer { isSending = false }
        let key = UUID()
        do {
            do {
                try await request(item, key)
            } catch RecordingFailure.failed {
                try await Task.sleep(for: .seconds(1))
                try await request(item, key)
            }
        } catch let failure as RecordingFailure {
            explain(failure)
        } catch {
            return
        }
        await refresh()
    }

    /// A conflict with other airings to offer opens the conflict sheet; every other refusal is an alert.
    private func explain(_ failure: RecordingFailure) {
        if case .tunerConflict(let details) = failure, !details.alternatives.isEmpty {
            conflict = Conflict(program: options?.program.fullTitle ?? "", details: details)
        } else {
            problem = Self.problem(for: failure)
        }
    }

    private func refresh() async {
        guard let item else { return }
        let read = await recorder.options(item)
        guard self.item == item, !Task.isCancelled else { return }
        options = read
        // The server's view, when it answered (a press makes its source read the channel list again).
        if let read { setRecording(read.recording.flatMap { $0.state.isActive ? $0 : nil }, for: item) }
    }

    private func setRecording(_ status: RecordingStatus?, for channel: MediaItemID) {
        setActive(status, for: channel)
        guard channel == item else { return }
        if recording != status { recording = status }
        offerHandOff()
    }

    private func setActive(_ status: RecordingStatus?, for channel: MediaItemID) {
        let under = status.flatMap { $0.state == .recording ? $0 : nil }
        if active[channel] != under { active[channel] = under }
    }

    /// After a Record press on a tuner's channel, once the server records it: offer its stream, once.
    private func offerHandOff() {
        guard isTunerChannel, let item, pressedItem == item, let recording, recording.state == .recording,
              !offered.contains(recording.id) else { return }
        offered.insert(recording.id)
        handOff = HandOff(id: recording.id, item: item)
    }

    private func show(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: Self.noticeDuration)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    private func reset() {
        pendingRefresh?.cancel()
        pendingRefresh = nil
        item = nil
        pressedItem = nil
        isTunerChannel = false
        if options != nil { options = nil }
        if recording != nil { recording = nil }
        if handOff != nil { handOff = nil }
    }
}
