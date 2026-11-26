import Foundation
import HTTPMPEG2Kit

/// A server the user added for its library (Bullpen, Plex): the Library pane lists it by name, and Home asks it
/// to reread its shelves when it appears.
public nonisolated protocol LibraryServerSource: MediaSource {
    var name: String { get }
    /// Reads the server's shelves again and publishes them to `shelfContributions()`.
    func refresh() async
    /// The suspected commercial breaks in an item the server found them in (a recording), for "Skip Commercials".
    /// Asks the server; `.none` for an item it has no breaks for.
    func adBreaks(for itemID: MediaItemID) async throws -> AdBreakList

    // MARK: Recording (a DVR), only on a user action

    /// What can be recorded on a live channel (`itemID`) now; nil when it can't record (no DVR, no guide data).
    func recordingOptions(for itemID: MediaItemID) async throws -> RecordingOptions?
    /// Records the programme on `itemID` now. `key` is one per press, reused on a retry, so a lost reply records
    /// once. Throws `RecordingFailure` when refused.
    func record(_ itemID: MediaItemID, from start: RecordingStart, key: UUID) async throws -> RecordingStatus
    /// Records every episode of the series on `itemID` now; the recording of this airing, when the rule made one.
    func recordSeries(_ itemID: MediaItemID, key: UUID) async throws -> RecordingStatus?
    /// Stops a recording under way (what was recorded is kept), or cancels a scheduled one.
    func stopRecording(_ recordingID: String, key: UUID) async throws
    /// Moves a recording's end to `end`.
    func extendRecording(_ recordingID: String, until end: Date, key: UUID) async throws -> RecordingStatus
    /// A recording as the DVR has it now.
    func recording(_ recordingID: String) async throws -> RecordingStatus
    /// Records an airing by its handle, from its start: another airing a tuner conflict offered
    /// (`RecordingConflict.alternatives`), or one picked in the guide (`GuideAiring.recordHandle`).
    func recordAlternative(_ alternativeID: String, key: UUID) async throws -> RecordingStatus
    /// Records every episode of the series a guide airing belongs to (`GuideAiring.recordHandle`, where
    /// `canRecordSeries`); the recording of that airing, when the rule made one.
    func recordSeries(airing handle: String, key: UUID) async throws -> RecordingStatus?
    /// The server's own live channel for a tuner's channel (the same lineup source and guide number), so a channel
    /// played straight from a tuner can be recorded by the server. Nil when the server doesn't carry it.
    func liveChannel(for channel: ChannelKey) async -> MediaItemID?

    // MARK: Guide

    /// The server's guide for `start ..< end` (it may return less: a server caps one request), for its own live
    /// channels and the tuner channels it carries. Nil for a server without a guide. Asks the server every time, so
    /// the caller sets the pace; an unchanged window costs a conditional request.
    func guide(from start: Date, to end: Date) async throws -> GuideWindow?

    // MARK: Events

    /// Keeps the source current from its server's event stream until cancelled: one connection, reconnected after a
    /// drop from where it left off. The host runs it only while the app is in front. Returns at once for a server
    /// without events. It doesn't connect before something else has read the server.
    func followEvents() async
    /// What the server says changed, while `followEvents()` runs. Starts with whether the event stream is connected.
    ///
    /// An actor that implements it must declare it `async` (see `MediaSource.shelfContributions()`).
    func changes() async -> AsyncStream<LibraryChange>
}

public extension LibraryServerSource {
    /// Servers that don't detect commercial breaks have none.
    func adBreaks(for itemID: MediaItemID) async throws -> AdBreakList { .none }

    /// Servers that aren't DVRs record nothing.
    func recordingOptions(for itemID: MediaItemID) async throws -> RecordingOptions? { nil }

    func record(_ itemID: MediaItemID, from start: RecordingStart, key: UUID) async throws -> RecordingStatus {
        throw RecordingFailure.failed(nil)
    }

    func recordSeries(_ itemID: MediaItemID, key: UUID) async throws -> RecordingStatus? {
        throw RecordingFailure.failed(nil)
    }

    func stopRecording(_ recordingID: String, key: UUID) async throws {
        throw RecordingFailure.failed(nil)
    }

    func extendRecording(_ recordingID: String, until end: Date, key: UUID) async throws -> RecordingStatus {
        throw RecordingFailure.failed(nil)
    }

    func recording(_ recordingID: String) async throws -> RecordingStatus {
        throw MediaSourceError.notFound(MediaItemID(source: id, key: recordingID))
    }

    func recordAlternative(_ alternativeID: String, key: UUID) async throws -> RecordingStatus {
        throw RecordingFailure.failed(nil)
    }

    func recordSeries(airing handle: String, key: UUID) async throws -> RecordingStatus? {
        throw RecordingFailure.failed(nil)
    }

    func liveChannel(for channel: ChannelKey) async -> MediaItemID? { nil }

    /// Servers without a guide have none.
    func guide(from start: Date, to end: Date) async throws -> GuideWindow? { nil }

    /// Servers without an event stream have nothing to follow.
    func followEvents() async {}

    func changes() async -> AsyncStream<LibraryChange> {
        AsyncStream { continuation in
            continuation.yield(.following(false))
            continuation.finish()
        }
    }
}
