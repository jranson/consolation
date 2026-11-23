import Foundation

/// A schema.org `BroadcastEvent` a player can record: its programme, its CRIDs, its action links (`rel/record`,
/// `rel/record-series`) and, once it is scheduled or recording, its recording's URL.
public nonisolated struct BullpenAiring: Hashable, Sendable {
    public var programme: ChannelGuide.Programme
    /// The programme's CRID.
    public var identifier: String?
    /// The series' CRID, for a series rule.
    public var seriesIdentifier: String?
    public var recordHref: String?
    public var recordSeriesHref: String?
    /// `recording`: present while this airing is scheduled or recording.
    public var recordingHref: String?

    init?(_ event: KeyedDecodingContainer<JSONKey>) {
        guard let programme = BullpenChannel.programme(event) else { return nil }
        self.programme = programme
        identifier = event.string("identifier")
        seriesIdentifier = event.nested("workPerformed")?.nested("partOfSeries")?.string("identifier")
        let links = event.array("links", of: BullpenChannel.Link.self)
        recordHref = links.first { $0.rel == BullpenVocabulary.record }?.href
        recordSeriesHref = links.first { $0.rel == BullpenVocabulary.recordSeries }?.href
        recordingHref = event.string("recording")
    }
}

/// `POST /api/v1/recordings`: one airing, or from now. `until` is always `program-end`; Bullpen resolves the
/// programme from the channel when the request names none.
nonisolated struct BullpenRecordingRequest: Encodable {
    var channel: String
    var program: String?
    /// `now` or `program-start`.
    var from: String
    var until = "program-end"
}

/// `POST /api/v1/recording-rules`: every airing of a series, on any channel, with the server's defaults otherwise.
nonisolated struct BullpenRecordingRuleRequest: Encodable {
    var series: String
}

/// The scheduled airings in a rule's reply, to find the one on now.
nonisolated struct BullpenRecordingRule: Decodable {
    var scheduled: [BullpenRecording]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        scheduled = container.array("scheduled", of: BullpenRecording.self)
    }
}

/// `PATCH /api/v1/recordings/{id}` (a JSON Merge Patch): a new end.
nonisolated struct BullpenRecordingPatch: Encodable {
    var until: String
}

/// A tuner-conflict problem's `conflicts`: the recordings that hold the tuners then.
nonisolated struct BullpenConflictProblem: Decodable {
    var conflicts: [BullpenRecording]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        conflicts = container.array("conflicts", of: BullpenRecording.self)
    }
}

extension RecordingFailure {
    /// The failure a refused Bullpen request stands for, from its status and Problem Details type.
    nonisolated init(bullpen response: RemoteResponse) {
        let problem = response.problem
        let message = problem?.message
        let type = problem?.type
        if type == BullpenVocabulary.problem("tuner-conflict") {
            let conflicts = (try? JSONDecoder().decode(BullpenConflictProblem.self, from: response.body))?.conflicts
            self = .tunerConflict(detail: message, conflicting: (conflicts ?? []).compactMap(\.fullTitle))
        } else if type == BullpenVocabulary.problem("recording-finished") {
            self = .alreadyFinished
        } else if type == BullpenVocabulary.problem("program-not-found") {
            self = .programNotFound(message)
        } else if type == BullpenVocabulary.problem("storage-full") || response.status == 507 {
            self = .storageFull(message)
        } else if response.status == 401 || response.status == 403 {
            self = .notAllowed(message)
        } else {
            self = .failed(message ?? "The server answered HTTP \(response.status).")
        }
    }
}
