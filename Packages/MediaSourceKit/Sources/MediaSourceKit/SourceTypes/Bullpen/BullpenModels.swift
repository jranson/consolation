import Foundation

/// Bullpen's own vocabulary: link relations, problem types and terms under `https://centennialoss.org/bullpen/`.
/// These are names, never fetched.
public nonisolated enum BullpenVocabulary {
    public static let namespace = "https://centennialoss.org/bullpen/"
    public static let bonjourType = "_bullpen._tcp"
    /// The port a server listens on unless configured otherwise.
    public static let defaultPort = 7992

    public static func relation(_ name: String) -> String {
        namespace + "rel/" + name
    }

    public static let channels = relation("channels")
    public static let library = relation("library")
    public static let recordings = relation("recordings")
    /// A recording's publication links its recording resource (which carries its ad breaks).
    public static let recording = relation("recording")
    public static let events = relation("events")
    public static let guide = relation("guide")
    /// The `CLASS` of the `EXT-X-DATERANGE` that marks each programme in a live playlist.
    public static let programClass = namespace + "ns/program"
    /// An airing's action links: record it, or make a series rule.
    public static let record = relation("record")
    public static let recordSeries = relation("record-series")
    public static let recordingRules = relation("recording-rules")
    /// What every event type starts with (`org.centennialoss.bullpen.recording.started`).
    public static let eventPrefix = "org.centennialoss.bullpen."

    public static func problem(_ name: String) -> String {
        namespace + "problems/" + name
    }
    public static let oidcIssuer = relation("oidc-issuer")
    public static let serviceMeta = "service-meta"
}

/// `GET /api/v1/server`: the server's identity and how it signs in.
public nonisolated struct BullpenServerInfo: Hashable, Sendable, Decodable {
    public nonisolated struct Auth: Hashable, Sendable, Decodable {
        public var required: Bool
        public var issuer: String?
        /// How media links authenticate: `none`, `bearer` or `signed-path`.
        public var media: String?
    }

    /// `bullpen:<uuid>`, the same as the Bonjour TXT key `id`: the source's identity.
    public var id: String
    public var name: String
    public var version: String?
    public var auth: Auth?

    /// The source this server is. An id without the `bullpen:` prefix (a TXT record's bare UUID) gets it.
    public var sourceID: SourceID {
        SourceID.bullpen(serverID: id)
    }
}

/// `GET /api/v1/channels`: schema.org `BroadcastChannel`s in guide-number order.
public nonisolated struct BullpenChannelList: Sendable, Decodable {
    public var channels: [BullpenChannel]

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        channels = container.array("channels", of: BullpenChannel.self)
    }
}

public nonisolated struct BullpenChannel: Hashable, Sendable, Decodable {
    public nonisolated struct Link: Hashable, Sendable, Decodable {
        public var rel: String?
        public var href: String
        public var type: String?
    }

    /// `bullpen:ch/antenna-9-1`.
    public var identifier: String
    public var name: String?
    /// The guide number, `9.1`.
    public var number: String
    public var lineupSource: String?
    public var callSign: String?
    public var isHidden: Bool
    public var links: [Link]
    /// `onNow` and `upNext`, when the server has guide data for the channel.
    public var guide: ChannelGuide?
    /// What is on now and next, with their record links and recordings, when the guide has them.
    public var onNow: BullpenAiring?
    public var upNext: BullpenAiring?

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        guard let identifier = container.string("identifier"), let number = container.string("broadcastChannelId")
        else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no channel"))
        }
        self.identifier = identifier
        self.number = number
        name = container.string("name")
        lineupSource = container.string("lineupSource")
        callSign = container.string("callSign")
        isHidden = container.bool("hidden") ?? false
        links = container.array("links", of: Link.self)
        onNow = container.nested("onNow").flatMap(BullpenAiring.init)
        upNext = container.nested("upNext").flatMap(BullpenAiring.init)
        guide = ChannelGuide(onNow: container.nested("onNow").flatMap(Self.programme),
                             upNext: container.nested("upNext").flatMap(Self.programme)).nilIfEmpty
    }

    /// A schema.org `BroadcastEvent`: its times, and the title of what it broadcasts (`workPerformed`), with the
    /// series' name first. Nil without both times or any title, or when it ends before it starts.
    static func programme(_ event: KeyedDecodingContainer<JSONKey>) -> ChannelGuide.Programme? {
        guard let start = event.date("startDate"), let end = event.date("endDate"), end > start else { return nil }
        let work = event.nested("workPerformed")
        let name = work?.string("name").flatMap(Self.nonEmpty)
        let series = work?.nested("partOfSeries")?.string("name").flatMap(Self.nonEmpty)
        guard let title = series ?? name ?? event.string("name").flatMap(Self.nonEmpty) else { return nil }
        return ChannelGuide.Programme(title: title, episodeTitle: series == nil ? nil : name, start: start, end: end)
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The airing on at `date`: `onNow` until it ends, then `upNext` (a channel list read a while ago).
    public func airing(at date: Date) -> BullpenAiring? {
        [onNow, upNext].compactMap(\.self).first { $0.programme.start <= date && date < $0.programme.end }
    }

    /// The stream to play: HLS, else the MPEG-TS passthrough, else DASH.
    public func streamLink() -> Link? {
        let streams = links.filter { $0.rel == "alternate" }
        for type in ["application/vnd.apple.mpegurl", "video/mp2t", "application/dash+xml"] {
            if let link = streams.first(where: { OPDSLink(href: $0.href, type: $0.type).mediaType == type }) {
                return link
            }
        }
        return nil
    }
}

/// `GET /api/v1/recordings/{id}` (and a recording a POST or PATCH returns): its state, names and times, and its
/// ad breaks.
public nonisolated struct BullpenRecording: Sendable, Decodable {
    public var id: String?
    public var state: RecordingState
    public var title: String?
    public var episodeTitle: String?
    /// The programme's CRID.
    public var program: String?
    /// The planned start and end, padding included.
    public var from: Date?
    public var until: Date?
    /// The `self` link, relative to the server.
    public var selfHref: String?
    /// What ad detection found; nil until detection has been asked for.
    public var adBreaks: AdBreakList?

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        id = container.string("id")
        state = container.string("state").flatMap(RecordingState.init(rawValue:)) ?? .unknown
        title = container.string("title")
        episodeTitle = container.string("episodeTitle")
        program = container.string("program") ?? container.string("programme")
        from = container.date("from")
        until = container.date("until")
        selfHref = container.array("links", of: BullpenChannel.Link.self).first { $0.rel == "self" }?.href
        adBreaks = container.nested("adBreaks").map(Self.adBreaks)
    }

    /// "Example Show: The Second One", or whichever it has.
    public var fullTitle: String? {
        switch (title, episodeTitle) {
        case let (title?, episode?) where episode != title: "\(title): \(episode)"
        case let (title?, _): title
        case let (nil, episode): episode
        }
    }

    /// `pending` may find more; `complete`, `failed` and `cancelled` (and anything new) keep what was found, which a
    /// repeat detection leaves in place until it has its own.
    static func adBreaks(_ container: KeyedDecodingContainer<JSONKey>) -> AdBreakList {
        let breaks = container.array("breaks", of: Range.self)
            .filter { $0.end > $0.start }
            .map { AdBreak(start: $0.start, end: $0.end) }
        return AdBreakList(breaks: breaks, isPending: container.string("status") == "pending")
    }

    private nonisolated struct Range: Decodable {
        var start: Double
        var end: Double
    }
}

extension SourceID {
    static let bullpenPrefix = "bullpen:"

    /// A Bullpen server, by the id it reports (`bullpen:<uuid>`), so a changed address is the same source.
    public static func bullpen(serverID: String) -> SourceID {
        SourceID(raw: serverID.hasPrefix(bullpenPrefix) ? serverID : bullpenPrefix + serverID)
    }
}
