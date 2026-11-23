//
//  RecordingController.swift
//  Consolation
//
//  The player's Record menu: while a server's live channel plays (a Bullpen channel), what the server can record on
//  it now, and the presses behind the menu (record this program from its start or from now, record the series, stop,
//  extend). Each press sends one request with its own idempotency key, retried once with the same key, so a lost
//  reply records once. Nothing is sent without a press. The options are read again every 30 s while the channel plays
//  (until the server's event stream takes over), so a recording starting or ending shows.
//

import Foundation
import MediaSourceKit
import Observation

@Observable
final class RecordingController {
    /// The server calls, injected (the registry's sources, or a stand-in for UI tests).
    struct Recorder {
        var options: @MainActor (MediaItemID) async -> RecordingOptions?
        var record: @MainActor (MediaItemID, RecordingStart, UUID) async throws -> RecordingStatus
        var recordSeries: @MainActor (MediaItemID, UUID) async throws -> RecordingStatus?
        var stop: @MainActor (MediaItemID, String, UUID) async throws -> Void
        var extend: @MainActor (MediaItemID, String, Date, UUID) async throws -> RecordingStatus
    }

    /// Why a press didn't work, for an alert.
    struct Problem: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let message: String
    }

    /// What can be recorded on the playing channel; nil when nothing can (not a server's channel, no guide data).
    private(set) var options: RecordingOptions?
    /// The recording of the programme on now, while it is scheduled or under way.
    private(set) var recording: RecordingStatus?
    /// A press is being sent.
    private(set) var isSending = false
    var problem: Problem?

    @ObservationIgnored private var item: MediaItemID?
    @ObservationIgnored private let recorder: Recorder

    static let refreshInterval: Duration = .seconds(30)
    static let extension30: TimeInterval = 30 * 60

    init(recorder: Recorder) {
        self.recorder = recorder
    }

    var isRecording: Bool { recording?.state == .recording }

    /// Follows the session while it plays one live item from a library server, until cancelled (the item changes).
    func follow(_ session: PlayerSession) async {
        reset()
        defer { reset() }
        guard !session.isMultiView, let playing = Self.recordable(session.item) else { return }
        await select(playing)
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.refreshInterval)
            await refresh()
        }
    }

    /// The item the menu records, and what its server can record on it.
    func select(_ playing: MediaItemID) async {
        item = playing
        await refresh()
    }

    func record(from start: RecordingStart) async {
        await send { [recorder] item, key in
            self.recording = try await recorder.record(item, start, key)
        }
    }

    func recordSeries() async {
        await send { [recorder] item, key in
            if let made = try await recorder.recordSeries(item, key) { self.recording = made }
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
            self.recording = nil
        }
    }

    /// Records 30 minutes past the current end.
    func extend() async {
        guard let current = recording, let end = current.end ?? options?.program.end else { return }
        await send { [recorder] item, key in
            self.recording = try await recorder.extend(item, current.id, end.addingTimeInterval(Self.extension30), key)
        }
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
            problem = Self.problem(for: failure)
        } catch {
            return
        }
        await refresh()
    }

    private func refresh() async {
        guard let item else { return }
        let read = await recorder.options(item)
        guard self.item == item, !Task.isCancelled else { return }
        options = read
        // The server's view, when it answered (a press makes its source read the channel list again).
        if let read { recording = read.recording.flatMap { $0.state.isActive ? $0 : nil } }
    }

    private func reset() {
        item = nil
        if options != nil { options = nil }
        if recording != nil { recording = nil }
    }

    static func problem(for failure: RecordingFailure) -> Problem {
        switch failure {
        case let .tunerConflict(detail, conflicting):
            let holding = conflicting.isEmpty ? nil
                : String(localized: "Recording then: \(conflicting.formatted(.list(type: .and))).")
            return Problem(title: String(localized: "No Tuner Is Free"),
                           message: [detail, holding].compactMap(\.self).joined(separator: "\n"))
        case .programNotFound(let message):
            return Problem(title: String(localized: "Can't Record This Program"),
                           message: message ?? String(localized: "The server's guide doesn't list it."))
        case .storageFull(let message):
            return Problem(title: String(localized: "Recording Storage Is Full"), message: message ?? "")
        case .notAllowed(let message):
            return Problem(title: String(localized: "Not Allowed to Record"),
                           message: message ?? String(localized: "This server didn't let this device record."))
        case .alreadyFinished:
            return Problem(title: String(localized: "Already Finished"),
                           message: String(localized: "The recording has already finished."))
        case .failed(let message):
            return Problem(title: String(localized: "Couldn't Record"),
                           message: message ?? String(localized: "The server didn't answer."))
        }
    }

    /// A library server's live item; in UI tests (`recordsAnything`), whatever plays.
    static func recordable(_ item: PlayingItem?) -> MediaItemID? {
        if case .media(let media) = item, media.isLive { return media.item }
        if recordsAnything, item != nil { return MediaItemID(source: SourceID(raw: "test"), key: "test") }
        return nil
    }

    #if DEBUG
    /// `-ConsolationTestRecording YES` (UI tests): whatever plays can be recorded, by a stand-in with no server.
    static var recordsAnything: Bool { UserDefaults.standard.bool(forKey: "ConsolationTestRecording") }
    #else
    static let recordsAnything = false
    #endif
}
