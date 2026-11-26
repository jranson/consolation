import Foundation
import PlaybackKit

/// A programme marked in an HLS media playlist by an `EXT-X-DATERANGE` tag (RFC 8216 §4.3.2.7): when it starts and
/// ends on the wall clock, and what the packager says about it in its own `X-` attributes. With these a player knows
/// what is on at any position of a live or time-shifted stream without asking a guide.
public nonisolated struct ProgrammeDateRange: Hashable, Sendable, Identifiable {
    /// The tag's `ID`, unique in the playlist.
    public var id: String
    /// The tag's `CLASS`: a packager's name for what its ranges mean.
    public var rangeClass: String?
    public var start: Date
    /// `END-DATE`, else the start plus `DURATION`, else plus `PLANNED-DURATION`; nil when the tag gives none.
    public var end: Date?
    /// The end comes from `PLANNED-DURATION` alone: the programme is still on and may run long.
    public var isPlanned: Bool
    /// The packager's own attributes, by name (`X-TITLE`, `X-CRID`).
    public var attributes: [String: String]

    public init(id: String, rangeClass: String? = nil, start: Date, end: Date? = nil, isPlanned: Bool = false,
                attributes: [String: String] = [:]) {
        self.id = id
        self.rangeClass = rangeClass
        self.start = start
        self.end = end
        self.isPlanned = isPlanned
        self.attributes = attributes
    }

    /// `X-TITLE`.
    public var title: String? { attributes["X-TITLE"] }
    /// `X-CRID`: the programme's identifier.
    public var programmeID: String? { attributes["X-CRID"] }
    /// `X-SERIES-CRID`: its series' identifier.
    public var seriesID: String? { attributes["X-SERIES-CRID"] }

    /// The range as a guide programme, when it has a title and an end after its start.
    public var programme: ChannelGuide.Programme? {
        guard let title, !title.isEmpty, let end, end > start else { return nil }
        return ChannelGuide.Programme(title: title, start: start, end: end)
    }

    public func contains(_ date: Date) -> Bool {
        guard date >= start else { return false }
        return end.map { date < $0 } ?? true
    }

    /// The date ranges of a media playlist, in start order. A tag without an `ID` or a readable `START-DATE` is
    /// skipped; a repeated `ID` merges into the first (a later tag adds the `END-DATE` to a range that was open).
    /// - Parameter rangeClass: only ranges of this `CLASS`; nil for all.
    public static func ranges(inPlaylist text: String, ofClass rangeClass: String? = nil) -> [ProgrammeDateRange] {
        var ranges: [ProgrammeDateRange] = []
        var index: [String: Int] = [:]
        for line in HLSPlaylistLines(text) where line.tag == "EXT-X-DATERANGE" {
            let attributes = HLSAttributeList.parse(line.value)
            guard let rangeID = attributes["ID"], !rangeID.isEmpty else { continue }
            if let known = index[rangeID] {
                ranges[known].merge(attributes)
            } else if let range = ProgrammeDateRange(attributes) {
                index[rangeID] = ranges.count
                ranges.append(range)
            }
        }
        return ranges.filter { rangeClass == nil || $0.rangeClass == rangeClass }.sorted { $0.start < $1.start }
    }

    /// The range on at `date`: the latest one that has started and not ended.
    public static func current(in ranges: [ProgrammeDateRange], at date: Date) -> ProgrammeDateRange? {
        ranges.last { $0.contains(date) }
    }

    /// A range an engine collected from the stream (AVPlayer reads the playlists itself), with its end worked out
    /// the same way as from playlist text.
    public init(_ range: PlaybackDateRange) {
        id = range.id
        rangeClass = range.rangeClass
        start = range.start
        end = nil
        isPlanned = false
        attributes = [:]
        merge(range.attributes)
        if let end = range.end, end >= start {
            self.end = end
            isPlanned = false
        }
    }

    /// The programme on at `date` among an engine's ranges: the latest of `rangeClass` that has started and not
    /// ended and has a title (any class when nil).
    public static func programme(in ranges: [PlaybackDateRange], at date: Date,
                                 ofClass rangeClass: String? = nil) -> ChannelGuide.Programme? {
        let read = ranges.map(ProgrammeDateRange.init)
            .filter { (rangeClass == nil || $0.rangeClass == rangeClass) && $0.programme != nil }
        return current(in: read, at: date)?.programme
    }

    private init?(_ attributes: [String: String]) {
        guard let rangeID = attributes["ID"], let start = attributes["START-DATE"].flatMap(OPDSDates.parse)
        else { return nil }
        id = rangeID
        self.start = start
        rangeClass = attributes["CLASS"]
        end = nil
        isPlanned = false
        self.attributes = [:]
        merge(attributes)
    }

    private mutating func merge(_ added: [String: String]) {
        for (name, value) in added where name.hasPrefix("X-") { attributes[name] = value }
        func seconds(_ name: String) -> Double? {
            added[name].flatMap(Double.init).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }
        if let date = added["END-DATE"].flatMap(OPDSDates.parse), date >= start {
            (end, isPlanned) = (date, false)
        } else if let duration = seconds("DURATION") {
            (end, isPlanned) = (start.addingTimeInterval(duration), false)
        } else if let planned = seconds("PLANNED-DURATION"), end == nil || isPlanned {
            (end, isPlanned) = (start.addingTimeInterval(planned), true)
        }
    }
}

/// The wall clock of an HLS media playlist, from its `EXT-X-PROGRAM-DATE-TIME` tags: turns an offset from the
/// playlist's first segment into a date, and back.
public nonisolated struct PlaylistClock: Hashable, Sendable {
    /// Where the wall clock is known: a segment's offset from the first segment, and its date.
    public nonisolated struct Anchor: Hashable, Sendable {
        public var offset: TimeInterval
        public var date: Date
    }

    /// In playlist order: the first segment and every one after a discontinuity carry a date.
    public var anchors: [Anchor]
    /// The segments' durations, added up.
    public var duration: TimeInterval

    /// Nil for a playlist without a readable `EXT-X-PROGRAM-DATE-TIME`.
    public init?(playlist text: String) {
        var anchors: [Anchor] = []
        var offset: TimeInterval = 0
        var pending: Date?
        for line in HLSPlaylistLines(text) {
            switch line.tag {
            case "EXT-X-PROGRAM-DATE-TIME":
                pending = OPDSDates.parse(line.value.trimmingCharacters(in: .whitespaces))
            case "EXTINF":
                // The date belongs to the segment that follows it.
                if let date = pending { anchors.append(Anchor(offset: offset, date: date)) }
                pending = nil
                let seconds = line.value.split(separator: ",", maxSplits: 1).first.flatMap { Double($0) } ?? 0
                if seconds.isFinite, seconds > 0 { offset += seconds }
            default:
                break
            }
        }
        guard !anchors.isEmpty else { return nil }
        self.anchors = anchors
        duration = offset
    }

    /// The wall-clock time `offset` seconds after the playlist's first segment, from the nearest date at or before
    /// it (the first one, for an offset before every date).
    public func date(atOffset offset: TimeInterval) -> Date {
        let anchor = anchors.last { $0.offset <= offset } ?? anchors[0]
        return anchor.date.addingTimeInterval(offset - anchor.offset)
    }

    /// The offset playing at `date`, or nil for a date before the playlist begins or after it ends.
    public func offset(at date: Date) -> TimeInterval? {
        guard let anchor = anchors.last(where: { $0.date <= date }) else { return nil }
        let offset = anchor.offset + date.timeIntervalSince(anchor.date)
        return offset <= duration ? offset : nil
    }
}

/// A playlist's tag lines: `#EXT-X-NAME:value` as (`EXT-X-NAME`, `value`). Other lines (URIs, comments) are skipped.
nonisolated struct HLSPlaylistLines: Sequence {
    struct Line {
        var tag: Substring
        var value: String
    }

    private let lines: [Substring]

    init(_ text: String) {
        lines = text.split(omittingEmptySubsequences: true) { $0 == "\n" || $0 == "\r" }
    }

    func makeIterator() -> AnyIterator<Line> {
        var iterator = lines.makeIterator()
        return AnyIterator {
            while let line = iterator.next() {
                guard line.hasPrefix("#EXT") else { continue }
                let body = line.dropFirst()
                guard let colon = body.firstIndex(of: ":") else { return Line(tag: body, value: "") }
                return Line(tag: body[..<colon], value: String(body[body.index(after: colon)...]))
            }
            return nil
        }
    }
}

/// An HLS attribute list (RFC 8216 §4.2): `NAME=value` pairs separated by commas, where a quoted value may hold
/// commas. Quotes are removed; numbers and enumerated values stay as written.
nonisolated enum HLSAttributeList {
    static func parse(_ text: String) -> [String: String] {
        var attributes: [String: String] = [:]
        var name = ""
        var value = ""
        var inValue = false
        var inQuotes = false
        func store() {
            let key = name.trimmingCharacters(in: .whitespaces)
            if inValue, !key.isEmpty, attributes[key] == nil {
                attributes[key] = value.trimmingCharacters(in: .whitespaces)
            }
        }
        for character in text {
            switch character {
            case "\"" where inValue:
                inQuotes.toggle()
            case "," where !inQuotes:
                store()
                (name, value, inValue) = ("", "", false)
            case "=" where !inValue:
                inValue = true
            default:
                if inValue { value.append(character) } else { name.append(character) }
            }
        }
        store()
        return attributes
    }
}
