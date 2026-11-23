import Foundation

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
}
