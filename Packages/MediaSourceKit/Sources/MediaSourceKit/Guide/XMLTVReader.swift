import Foundation
import HTTPMPEG2Kit

/// The `XMLParser` delegate behind `XMLTVGuide`: collects channels as their elements close, matches them to the
/// lineup when the first programme arrives (XMLTV lists every channel before any programme), then keeps only the
/// matched channels' programmes that overlap the time asked for. Text is gathered only inside an element whose text
/// is kept, so a national file's other channels cost little more than the parse itself.
nonisolated final class XMLTVReader: NSObject, XMLParserDelegate {
    private(set) var sawRoot = false
    private(set) var channelCount = 0
    private(set) var matches: [ChannelKey: String] = [:]
    private(set) var programmes: [String: [GuideAiring]] = [:]

    private let lineup: [XMLTVGuide.LineupChannel]
    private let start: Date
    private let end: Date
    private var channels: [XMLTVGuide.Channel] = []
    private var wanted: Set<String>?
    private var kept = 0
    private var text = ""
    private var gathersText = false
    private var channel: XMLTVGuide.Channel?
    private var programme: Programme?
    private var episodeSystem: String?

    private struct Programme {
        var channel: String
        var start: Date
        var end: Date
        var title: String?
        var subtitle: String?
        var summary: String?
        var season: Int?
        var episode: Int?
        var isNew = false
    }

    private static let channelText: Set<String> = ["display-name", "lcn"]
    private static let programmeText: Set<String> = ["title", "sub-title", "desc", "episode-num"]

    init(lineup: [XMLTVGuide.LineupChannel], start: Date, end: Date) {
        self.lineup = lineup
        self.start = start
        self.end = end
    }

    /// Matches the channels read so far, once (also when the document had no programmes).
    func finishChannels() {
        guard wanted == nil else { return }
        matches = XMLTVGuide.match(channels, to: lineup)
        wanted = Set(matches.values)
        channels = []
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        gathersText = false
        switch name {
        case "tv":
            sawRoot = true
        case "channel":
            channel = attributes["id"].map { XMLTVGuide.Channel(id: $0, names: []) }
        case "programme":
            startProgramme(attributes)
        case "episode-num":
            episodeSystem = attributes["system"]
            gathersText = programme != nil
        case "new":
            programme?.isNew = true
        default:
            gathersText = programme != nil ? Self.programmeText.contains(name)
                : channel != nil && Self.channelText.contains(name)
        }
    }

    private func startProgramme(_ attributes: [String: String]) {
        finishChannels()
        programme = nil
        guard kept < XMLTVGuide.maxProgrammes, let id = attributes["channel"], wanted?.contains(id) == true,
              let begins = attributes["start"].flatMap(XMLTVGuide.date),
              let ends = attributes["stop"].flatMap(XMLTVGuide.date), ends > begins,
              ends > start, begins < end else { return }
        programme = Programme(channel: id, start: begins, end: ends)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        // One element's text is never worth more than this.
        if gathersText, text.utf8.count < 8192 { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = gathersText ? text.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        text = ""
        gathersText = false
        if programme != nil {
            endProgrammeElement(name, value)
        } else if channel != nil {
            endChannelElement(name, value)
        }
    }

    private func endChannelElement(_ name: String, _ value: String) {
        switch name {
        case "display-name":
            guard !value.isEmpty else { return }
            channel?.names.append(value)
            if channel?.number == nil { channel?.number = XMLTVGuide.guideNumber(value) }
        case "lcn":
            if let number = XMLTVGuide.guideNumber(value) { channel?.number = number }
        case "channel":
            if let channel {
                channelCount += 1
                if wanted == nil { channels.append(channel) }
            }
            channel = nil
        default:
            break
        }
    }

    private func endProgrammeElement(_ name: String, _ value: String) {
        switch name {
        case "title":
            if programme?.title == nil, !value.isEmpty { programme?.title = value }
        case "sub-title":
            if programme?.subtitle == nil, !value.isEmpty { programme?.subtitle = value }
        case "desc":
            if programme?.summary == nil, !value.isEmpty { programme?.summary = value }
        case "episode-num":
            if episodeSystem == "xmltv_ns" {
                let numbers = XMLTVGuide.episode(value)
                programme?.season = numbers.season
                programme?.episode = numbers.episode
            }
            episodeSystem = nil
        case "programme":
            finishProgramme()
        default:
            break
        }
    }

    private func finishProgramme() {
        defer { programme = nil }
        guard let programme, let title = programme.title else { return }
        kept += 1
        let start = Int(programme.start.timeIntervalSince1970)
        let airing = GuideAiring(id: "xmltv-\(start)",
                                 program: ChannelGuide.Programme(title: title, episodeTitle: programme.subtitle,
                                                                 start: programme.start, end: programme.end),
                                 summary: programme.summary, seasonNumber: programme.season,
                                 episodeNumber: programme.episode, isNew: programme.isNew)
        programmes[programme.channel, default: []].append(airing)
    }
}
