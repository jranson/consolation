import Foundation

/// Where a recording stands on the DVR that makes it.
public nonisolated enum RecordingState: String, Hashable, Sendable {
    case scheduled
    case recording
    case completed
    /// It ended with media missing (a lost signal).
    case partial
    case failed
    case cancelled
    /// Its media was deleted and the record kept.
    case deleted
    /// A state this app doesn't know yet.
    case unknown

    /// Scheduled or under way: it can still be stopped or extended.
    public var isActive: Bool {
        self == .scheduled || self == .recording
    }
}

/// One recording on a DVR, as the player shows it.
public nonisolated struct RecordingStatus: Hashable, Sendable {
    /// The source's own handle for it (Bullpen: its resource URL). Opaque to the app.
    public var id: String
    public var state: RecordingState
    public var title: String?
    /// The planned start and end, padding included.
    public var start: Date?
    public var end: Date?

    public init(id: String, state: RecordingState, title: String? = nil, start: Date? = nil, end: Date? = nil) {
        self.id = id
        self.state = state
        self.title = title
        self.start = start
        self.end = end
    }
}

/// What can be recorded on a live channel now: the programme on it, and the DVR's recording of it, if it has one.
public nonisolated struct RecordingOptions: Hashable, Sendable {
    /// What is on now.
    public var program: ChannelGuide.Programme
    /// The programme can be recorded from its start (what the server's buffer still holds) or from now.
    public var canRecordProgram: Bool
    /// The programme belongs to a series the DVR can make a rule for.
    public var canRecordSeries: Bool
    /// The DVR is already recording it, or has it scheduled.
    public var recording: RecordingStatus?

    public init(program: ChannelGuide.Programme, canRecordProgram: Bool, canRecordSeries: Bool,
                recording: RecordingStatus? = nil) {
        self.program = program
        self.canRecordProgram = canRecordProgram
        self.canRecordSeries = canRecordSeries
        self.recording = recording
    }
}

/// Where a new recording of the programme on now begins.
public nonisolated enum RecordingStart: Hashable, Sendable {
    /// From the programme's start, as far as the server's buffer reaches.
    case programStart
    case now
}

/// Why a recording request was refused.
public nonisolated enum RecordingFailure: Error, Hashable, Sendable {
    /// Every tuner is booked then: the recordings holding them, by title.
    case tunerConflict(detail: String?, conflicting: [String])
    /// The DVR doesn't know the programme, or has no guide data for it.
    case programNotFound(String?)
    /// The DVR's disk is full or over its quota.
    case storageFull(String?)
    /// Not signed in, or this account can't record.
    case notAllowed(String?)
    /// It already finished, so there is nothing to stop.
    case alreadyFinished
    /// Anything else, with the server's message when it sent one.
    case failed(String?)
}
