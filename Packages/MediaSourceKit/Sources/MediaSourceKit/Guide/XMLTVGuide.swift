import Foundation
import HTTPMPEG2Kit

/// A guide in the XMLTV format (the `tv` document many guide tools write), as it applies to the user's channels.
/// Read with Foundation's `XMLParser`, which never fetches external entities, as a stream: a national file of
/// hundreds of megabytes (gzipped or not) is read a chunk at a time, and only the programmes of channels that match
/// the lineup, within the time asked for, are kept. Bounded: programmes past `maxProgrammes` are dropped.
public nonisolated struct XMLTVGuide: Hashable, Sendable, Codable {
    /// A `channel` element.
    public nonisolated struct Channel: Hashable, Sendable {
        public var id: String
        /// Its `display-name`s, in document order.
        public var names: [String]
        /// The guide number ("9.1"), from `lcn` or a display name that is one.
        public var number: String?

        public init(id: String, names: [String], number: String? = nil) {
            self.id = id
            self.names = names
            self.number = number
        }
    }

    /// One of the user's tuner channels, to match against the document's channels.
    public nonisolated struct LineupChannel: Hashable, Sendable {
        public var key: ChannelKey
        /// The lineup's name for it: a call sign ("KDDD-HD") or a network ("Example Movies").
        public var name: String

        public init(key: ChannelKey, name: String) {
            self.key = key
            self.name = name
        }
    }

    public static let maxProgrammes = 200_000

    /// How many channels the document lists.
    public var channelCount: Int
    /// Each matched tuner channel's document channel id.
    public var matches: [ChannelKey: String]
    /// The matched channels' programmes by document channel id, in start order.
    public var programmes: [String: [GuideAiring]]

    /// Reads a document in memory; throws when it isn't XMLTV.
    public init(data: Data, lineup: [LineupChannel], from start: Date = .distantPast,
                to end: Date = .distantFuture) throws(RemoteDocumentError) {
        try self.init(parser: XMLParser(data: data), lineup: lineup, from: start, to: end)
    }

    /// Reads a document from a file, gzipped or not, without loading it whole; throws when it isn't XMLTV.
    public init(contentsOf file: URL, lineup: [LineupChannel], from start: Date = .distantPast,
                to end: Date = .distantFuture) throws(RemoteDocumentError) {
        let stream: InflatingInputStream
        do {
            stream = try InflatingInputStream(file: file)
        } catch {
            throw .unreachable(error.localizedDescription)
        }
        try self.init(parser: XMLParser(stream: stream), lineup: lineup, from: start, to: end)
    }

    private init(parser: XMLParser, lineup: [LineupChannel], from start: Date,
                 to end: Date) throws(RemoteDocumentError) {
        let reader = XMLTVReader(lineup: lineup, start: start, end: end)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        let parsed = parser.parse()
        guard reader.sawRoot, parsed || reader.channelCount > 0 else { throw .malformed("not XMLTV") }
        reader.finishChannels()
        channelCount = reader.channelCount
        matches = reader.matches
        programmes = reader.programmes.mapValues(GuideListing.tidied)
    }

    /// How many programmes were kept.
    public var programmeCount: Int {
        programmes.values.reduce(0) { $0 + $1.count }
    }

    /// The matched channels' programmes that overlap `start ..< end`, as listings for their tuner channels.
    public func window(from start: Date, to end: Date) -> GuideWindow {
        let listings = matches.sorted { $0.key < $1.key }.compactMap { key, id -> GuideListing? in
            let airings = GuideListing(channel: key, airings: programmes[id] ?? []).airings(from: start, to: end)
            return airings.isEmpty ? nil : GuideListing(channel: key, airings: airings)
        }
        return GuideWindow(start: start, end: end, listings: listings)
    }

    /// Which document channel each tuner channel takes, best first: the same guide number (`lcn`, or a display name
    /// that is one); else a display name the same as the lineup's name; else the same call sign ("KDDD-DT" for a
    /// lineup's "KDDD-HD" or "KDDDDT1"), which goes only to the lowest-numbered channel of that call sign in each
    /// lineup source, since a station's other channels air other programmes.
    static func match(_ channels: [Channel], to lineup: [LineupChannel]) -> [ChannelKey: String] {
        var byNumber: [String: String] = [:]
        var byName: [String: String] = [:]
        var byCallSign: [String: String] = [:]
        for channel in channels {
            if let number = channel.number, byNumber[number] == nil { byNumber[number] = channel.id }
            for name in channel.names {
                let folded = name.trimmingCharacters(in: .whitespaces).lowercased()
                if byName[folded] == nil { byName[folded] = channel.id }
                if let sign = callSign(name), byCallSign[sign] == nil { byCallSign[sign] = channel.id }
            }
        }
        var primaries: [String: ChannelKey] = [:]
        for item in lineup {
            guard let sign = callSign(item.name) else { continue }
            let station = "\(item.key.source.lowercased())|\(sign)"
            if let known = primaries[station], known < item.key { continue }
            primaries[station] = item.key
        }
        var matched: [ChannelKey: String] = [:]
        for item in lineup {
            let folded = item.name.trimmingCharacters(in: .whitespaces).lowercased()
            if let id = byNumber[item.key.guideNumber] ?? byName[folded] {
                matched[item.key] = id
            } else if let sign = callSign(item.name), let id = byCallSign[sign],
                      primaries["\(item.key.source.lowercased())|\(sign)"] == item.key {
                matched[item.key] = id
            }
        }
        return matched
    }

    /// The US or Canadian-style call sign a channel name is ("KDDD" for `KDDD`, `KDDD-DT`, `KDDD-HD`, `KDDD-TV`,
    /// `KDDDDT1`, `WDDD-LD`); nil for a name with anything else in it, or a subchannel's ("KDDD-DT2").
    static func callSign(_ name: String) -> String? {
        let upper = name.trimmingCharacters(in: .whitespaces).uppercased()
        let pattern = /^([KWC][A-Z]{2,3})(?:[-_ ]?(?:DT|HD|TV|LD|CD|LP|CA|D)?1?)$/
        guard let found = upper.wholeMatch(of: pattern) else { return nil }
        return String(found.1)
    }

    /// "9.1" for `9.1`, `9-1` or `9_1`; "702" for `702`; nil for anything that isn't a channel number.
    static func guideNumber(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(omittingEmptySubsequences: false) { ".-_".contains($0) }
        let areNumbers = parts.allSatisfy { part in
            !part.isEmpty && part.count <= 5 && part.allSatisfy { $0.isASCIIDigit }
        }
        guard (1...2).contains(parts.count), areNumbers else { return nil }
        return parts.joined(separator: ".")
    }

    /// An XMLTV time: `YYYYMMDDhhmmss` with any of the trailing fields left off, then an optional `+hhmm` offset
    /// (UTC without one).
    static func date(_ text: String) -> Date? {
        let pieces = text.split(separator: " ", omittingEmptySubsequences: true)
        guard let digits = pieces.first, digits.count >= 4, digits.count <= 14, digits.allSatisfy({ $0.isASCIIDigit })
        else { return nil }
        let padded = Array(String(digits) + String("00000101000000".dropFirst(digits.count)))
        func field(_ range: Range<Int>) -> Int { Int(String(padded[range])) ?? 0 }
        var parts = DateComponents()
        parts.year = field(0..<4)
        parts.month = field(4..<6)
        parts.day = field(6..<8)
        parts.hour = field(8..<10)
        parts.minute = field(10..<12)
        parts.second = field(12..<14)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let utc = calendar.date(from: parts) else { return nil }
        guard pieces.count > 1 else { return utc }
        let zone = pieces[1]
        guard zone.count == 5, let sign = zone.first, sign == "+" || sign == "-",
              let hours = Int(zone.dropFirst().prefix(2)), let minutes = Int(zone.suffix(2)) else { return utc }
        let offset = TimeInterval(hours * 3600 + minutes * 60)
        return utc.addingTimeInterval(sign == "+" ? -offset : offset)
    }

    /// `xmltv_ns` numbers are zero-based: "1.11." is season 2, episode 12.
    static func episode(_ text: String) -> (season: Int?, episode: Int?) {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false).map { field in
            Int(field.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "")
        }
        let season = fields.first.flatMap(\.self).map { $0 + 1 }
        let episode = fields.count > 1 ? fields[1].map { $0 + 1 } : nil
        return (season, episode)
    }
}

extension Character {
    nonisolated var isASCIIDigit: Bool { isASCII && isNumber }
}
