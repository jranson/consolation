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
    /// The channel it airs on (`publishedOn`).
    public var channelID: String?
    /// `workPerformed.description`.
    public var summary: String?
    public var seasonNumber: Int?
    public var episodeNumber: Int?
    /// `workPerformed.isNew`: a first run.
    public var isNew: Bool

    init?(_ event: KeyedDecodingContainer<JSONKey>) {
        guard let programme = BullpenChannel.programme(event) else { return nil }
        self.programme = programme
        identifier = event.string("identifier")
        seriesIdentifier = event.nested("workPerformed")?.nested("partOfSeries")?.string("identifier")
        let links = event.array("links", of: BullpenChannel.Link.self)
        recordHref = links.first { $0.rel == BullpenVocabulary.record }?.href
        recordSeriesHref = links.first { $0.rel == BullpenVocabulary.recordSeries }?.href
        recordingHref = event.string("recording")
        channelID = event.nested("publishedOn")?.string("@id")
        let work = event.nested("workPerformed")
        summary = work?.string("description")
        seasonNumber = work?.nested("partOfSeason")?.integer("seasonNumber")
        episodeNumber = work?.integer("episodeNumber")
        isNew = work?.bool("isNew") ?? false
    }
}

/// An airing as an array element (a conflict's `alternatives`); one that can't be read is dropped.
nonisolated struct BullpenAiringElement: Decodable {
    var airing: BullpenAiring

    init(from decoder: any Decoder) throws {
        guard let airing = BullpenAiring(try decoder.container(keyedBy: JSONKey.self)) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no airing"))
        }
        self.airing = airing
    }
}

/// What `RecordingAlternative.id` and `GuideAiring.recordHandle` hold for a Bullpen airing: enough to ask for its
/// recording, and for a rule for its series when it has one.
nonisolated struct BullpenAlternativeHandle: Codable {
    var href: String
    var channel: String
    var program: String?
    /// The series' CRID and the link that makes a rule for it; both or neither.
    var series: String?
    var seriesHref: String?

    init?(_ airing: BullpenAiring) {
        guard let href = airing.recordHref, let channel = airing.channelID else { return nil }
        self.href = href
        self.channel = channel
        program = airing.identifier
        if let series = airing.seriesIdentifier, let seriesHref = airing.recordSeriesHref {
            self.series = series
            self.seriesHref = seriesHref
        }
    }

    init?(handle: String) {
        guard let decoded = try? JSONDecoder().decode(Self.self, from: Data(handle.utf8)) else { return nil }
        self = decoded
    }

    var handle: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).flatMap { String(bytes: $0, encoding: .utf8) }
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

/// A tuner-conflict problem's `conflicts` (the recordings that hold the tuners then) and `alternatives` (the
/// programme's other airings).
nonisolated struct BullpenConflictProblem: Decodable {
    var conflicts: [BullpenRecording]
    var alternatives: [BullpenAiring]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        conflicts = container.array("conflicts", of: BullpenRecording.self)
        alternatives = container.array("alternatives", of: BullpenAiringElement.self).map(\.airing)
    }

    /// The airings that can be recorded instead, soonest first; the source adds their channels' names.
    var recordable: [RecordingAlternative] {
        alternatives.sorted { $0.programme.start < $1.programme.start }.compactMap { airing in
            guard let handle = BullpenAlternativeHandle(airing)?.handle else { return nil }
            return RecordingAlternative(id: handle, program: airing.programme)
        }
    }
}

extension RecordingFailure {
    /// The failure a refused Bullpen request stands for, from its status and Problem Details type.
    nonisolated init(bullpen response: RemoteResponse) {
        let problem = response.problem
        let message = problem?.message
        let type = problem?.type
        if type == BullpenVocabulary.problem("tuner-conflict") {
            let conflict = try? JSONDecoder().decode(BullpenConflictProblem.self, from: response.body)
            self = .tunerConflict(RecordingConflict(detail: message,
                                                    conflicting: (conflict?.conflicts ?? []).compactMap(\.fullTitle),
                                                    alternatives: conflict?.recordable ?? []))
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
