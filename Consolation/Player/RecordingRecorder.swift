//
//  RecordingRecorder.swift
//  Consolation
//
//  The server calls behind `RecordingController`, injected (the registry's sources, or a stand-in for UI tests), and
//  the words for a refused press.
//

import Foundation
import MediaSourceKit

extension RecordingController {
    struct Recorder {
        /// The DVR's channel for what plays; nil when no server records it.
        var target: @MainActor (PlayingItem) async -> RecordingTarget?
        var options: @MainActor (MediaItemID) async -> RecordingOptions?
        var record: @MainActor (MediaItemID, RecordingStart, UUID) async throws -> RecordingStatus
        var recordSeries: @MainActor (MediaItemID, UUID) async throws -> RecordingStatus?
        var stop: @MainActor (MediaItemID, String, UUID) async throws -> Void
        var extend: @MainActor (MediaItemID, String, Date, UUID) async throws -> RecordingStatus
        /// Records another airing, by its handle, on the server `MediaItemID` belongs to.
        var recordAlternative: @MainActor (MediaItemID, String, UUID) async throws -> RecordingStatus
        /// The server's own stream of its channel, ready to play.
        var stream: @MainActor (MediaItemID) async -> SourceMedia?

        init(target: @escaping @MainActor (PlayingItem) async -> RecordingTarget? = Recorder.libraryChannel,
             options: @escaping @MainActor (MediaItemID) async -> RecordingOptions?,
             record: @escaping @MainActor (MediaItemID, RecordingStart, UUID) async throws -> RecordingStatus,
             recordSeries: @escaping @MainActor (MediaItemID, UUID) async throws -> RecordingStatus?,
             stop: @escaping @MainActor (MediaItemID, String, UUID) async throws -> Void,
             extend: @escaping @MainActor (MediaItemID, String, Date, UUID) async throws -> RecordingStatus,
             recordAlternative: @escaping @MainActor (MediaItemID, String, UUID) async throws -> RecordingStatus
                = { _, _, _ in throw RecordingFailure.failed(nil) },
             stream: @escaping @MainActor (MediaItemID) async -> SourceMedia? = { _ in nil }) {
            self.target = target
            self.options = options
            self.record = record
            self.recordSeries = recordSeries
            self.stop = stop
            self.extend = extend
            self.recordAlternative = recordAlternative
            self.stream = stream
        }

        /// A library server's live item is its own DVR channel.
        static func libraryChannel(_ playing: PlayingItem) async -> RecordingTarget? {
            if case .media(let media) = playing, media.isLive { return RecordingTarget(item: media.item) }
            return nil
        }
    }

    static func problem(for failure: RecordingFailure) -> Problem {
        switch failure {
        case .tunerConflict(let conflict):
            let holding = conflict.conflicting.isEmpty ? nil
                : String(localized: "Recording then: \(conflict.conflicting.formatted(.list(type: .and))).")
            return Problem(title: String(localized: "No Tuner Is Free"),
                           message: [conflict.detail, holding].compactMap(\.self).joined(separator: "\n"))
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

    /// "The recording of Example Show failed. The channel's signal was lost."
    static func failureNotice(_ status: RecordingStatus, problem: String?) -> String {
        let what = status.state == .partial
            ? String(localized: "A recording is incomplete.") : String(localized: "A recording failed.")
        return [what, problem].compactMap(\.self).joined(separator: " ")
    }

    #if DEBUG
    /// `-ConsolationTestRecording YES` (UI tests): whatever plays can be recorded, by a stand-in with no server.
    static var recordsAnything: Bool { UserDefaults.standard.bool(forKey: "ConsolationTestRecording") }
    #else
    static let recordsAnything = false
    #endif
}
