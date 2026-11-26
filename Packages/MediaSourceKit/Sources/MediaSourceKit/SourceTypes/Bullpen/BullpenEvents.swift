import Foundation

/// One of Bullpen's events (its AsyncAPI document), from the CloudEvent that carries it. Types this doesn't know
/// are nil and ignored.
nonisolated enum BullpenEvent: Hashable, Sendable {
    /// `recording.scheduled`, `.started`, `.completed`, `.failed`, `.cancelled`, `.deleted`. `subject` is
    /// `recordings/<id>`; `problem` is the problem type of a failed or partial one.
    case recording(subject: String, state: RecordingState, channel: String?, from: Date?, until: Date?,
                   problem: String?)
    /// `guide.updated` or `rule.changed`.
    case guide
    /// `library.changed` or `artwork.changed`.
    case library

    init?(_ event: CloudEvent) {
        guard event.type.hasPrefix(BullpenVocabulary.eventPrefix) else { return nil }
        let name = event.type.dropFirst(BullpenVocabulary.eventPrefix.count)
        switch name {
        case "guide.updated", "rule.changed":
            self = .guide
        case "library.changed", "artwork.changed":
            self = .library
        default:
            guard name.hasPrefix("recording."), let subject = event.subject, subject.hasPrefix("recordings/"),
                  !subject.contains("..") else { return nil }
            let details = event.decodedData(RecordingData.self)
            let named = Self.states[String(name.dropFirst("recording.".count))]
            guard let state = details?.state.flatMap({ $0 == .unknown ? nil : $0 }) ?? named else { return nil }
            self = .recording(subject: subject, state: state, channel: details?.channel, from: details?.from,
                              until: details?.until, problem: details?.problem)
        }
    }

    /// The state an event type stands for, when its data doesn't say.
    private static let states: [String: RecordingState] = [
        "scheduled": .scheduled, "started": .recording, "completed": .completed, "failed": .failed,
        "cancelled": .cancelled, "deleted": .deleted
    ]

    private nonisolated struct RecordingData: Decodable {
        var state: RecordingState?
        var channel: String?
        var from: Date?
        var until: Date?
        var problem: String?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: JSONKey.self)
            state = container.string("state").map { RecordingState(rawValue: $0) ?? .unknown }
            channel = container.string("channel")
            from = container.date("from")
            until = container.date("until")
            problem = container.string("problem")
        }
    }

    /// Why a recording failed or came out partial, in words, from its problem type.
    static func explanation(ofProblem type: String?) -> String? {
        guard let type, type.hasPrefix(BullpenVocabulary.problem("")) else { return nil }
        return switch String(type.dropFirst(BullpenVocabulary.problem("").count)) {
        case "signal-lost", "no-signal": "The channel's signal was lost."
        case "storage-full": "The recording storage is full."
        case "tuner-conflict", "channel-unavailable": "No tuner was free."
        case "interrupted": "The server stopped during the recording."
        case "missed": "The server wasn't running when it was due."
        case "transcoder-failed", "stream-error": "The stream from the tuner failed."
        case "content-protected": "The channel is copy-protected."
        default: nil
        }
    }
}

/// What a `BullpenSource` keeps for its event stream.
nonisolated struct BullpenEventState {
    /// The newest event's ID, sent as `Last-Event-ID` so a reconnect misses nothing.
    var lastEventID: String?
    var isFollowing = false
    /// One `followEvents()` at a time.
    var isRunning = false
    /// The stream has opened before, so a reconnect that can't resume reads everything again.
    var hasOpened = false
    var observers = ChangeObservers()
    /// A burst of events publishes the shelves once.
    var shelfRefresh: Task<Void, Never>?
    /// How often a follower that started before anything read the server looks whether something has.
    var catalogPoll: Duration = .seconds(2)
    var backoff = ReconnectBackoff()
}
