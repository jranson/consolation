import Foundation
import HTTPMPEG2Kit
import MPEGTS

/// Collects the guide that broadcasters send over the air (ATSC PSIP): about twelve hours of titles and
/// descriptions per channel, read from a whole multiplex's transport stream. Nothing leaves the device and nothing
/// is asked of anyone; it only listens to bytes a tuner already delivers.
///
/// Feed it each full-multiplex stream the tuner broker opens (`TunerBroker.setMultiplexObserver`), which costs no
/// tuner: a single program's stream carries no guide, so there is nothing to collect while only those play.
/// Parsing runs on this actor, off the main actor.
public actor BroadcastGuideCollector {
    /// How often, at most, `onChange` is called while a multiplex is read.
    static let reportInterval: Duration = .seconds(20)

    /// The channels' listings by channel key (lower case), each as the newest read of its multiplex has it.
    private var listings: [String: GuideListing] = [:]
    private var onChange: (@Sendable () -> Void)?
    /// Titles or descriptions seen that used a compression the reader doesn't decode.
    public private(set) var undecodedTexts = 0

    public init() {}

    /// Called (on no particular actor) when a multiplex brought programmes not known before.
    public func setOnChange(_ action: (@Sendable () -> Void)?) {
        onChange = action
    }

    /// Reads the guide out of a multiplex until its bytes end. `lineupSource` is the lineup the multiplex's
    /// channels belong to ("Antenna"), for their channel keys.
    public func collect(from bytes: AsyncStream<Data>, lineupSource: String) async {
        var reader = PSIPReader()
        var reported = 0
        var lastReport = ContinuousClock.now - Self.reportInterval
        for await chunk in bytes {
            reader.feed(chunk)
            // The tables repeat every few seconds; only new events are worth a report, and not too often.
            guard reader.eventCount != reported, ContinuousClock.now - lastReport >= Self.reportInterval
            else { continue }
            reported = reader.eventCount
            lastReport = .now
            absorb(reader, lineupSource: lineupSource)
        }
        if reader.eventCount != reported { absorb(reader, lineupSource: lineupSource) }
    }

    /// Takes one stretch of a multiplex's bytes (a capture, a test).
    public func collect(_ data: Data, lineupSource: String) {
        var reader = PSIPReader()
        reader.feed(data)
        absorb(reader, lineupSource: lineupSource)
    }

    private func absorb(_ reader: PSIPReader, lineupSource: String) {
        undecodedTexts += reader.undecodedTexts
        var changed = false
        for listing in reader.listings() where !listing.programs.isEmpty {
            let key = ChannelKey(source: lineupSource, guideNumber: listing.channel.guideNumber)
            let made = GuideListing(channel: key, airings: listing.programs.map(Self.airing))
            let name = key.stringValue.lowercased()
            if listings[name] != made {
                listings[name] = made
                changed = true
            }
        }
        if changed { onChange?() }
    }

    private static func airing(_ program: PSIPProgram) -> GuideAiring {
        let start = Int(program.start.timeIntervalSince1970)
        return GuideAiring(id: "psip-\(program.eventID)-\(start)",
                           program: ChannelGuide.Programme(title: program.title, start: program.start,
                                                           end: program.end),
                           summary: program.summary)
    }

    /// What has been collected for `start ..< end`: each channel's airings that overlap it. Channels with nothing
    /// then are left out.
    public func window(from start: Date, to end: Date) -> GuideWindow {
        let kept = listings.values.compactMap { listing -> GuideListing? in
            let airings = listing.airings(from: start, to: end)
            return airings.isEmpty ? nil : GuideListing(channel: listing.channel, airings: airings)
        }
        return GuideWindow(start: start, end: end, listings: kept.sorted { first, second in
            (first.channel?.stringValue ?? "") < (second.channel?.stringValue ?? "")
        })
    }

    /// Everything collected, to keep across launches (`restore(_:)`).
    public func snapshot() -> [GuideListing] {
        listings.values.sorted { first, second in
            (first.channel?.stringValue ?? "") < (second.channel?.stringValue ?? "")
        }
    }

    /// Takes back what an earlier launch collected; a channel already read since keeps the newer read. Programmes
    /// that ended before `date` are left out.
    public func restore(_ kept: [GuideListing], endingAfter date: Date) {
        var changed = false
        for listing in kept {
            guard let key = listing.channel else { continue }
            let name = key.stringValue.lowercased()
            let airings = listing.airings.filter { $0.program.end > date }
            guard listings[name] == nil, !airings.isEmpty else { continue }
            listings[name] = GuideListing(channel: key, airings: airings)
            changed = true
        }
        if changed { onChange?() }
    }

    /// When what is known about each channel (by channel key, lower case) runs out: its last programme's end.
    public func coverage() -> [String: Date] {
        listings.compactMapValues { $0.airings.last?.program.end }
    }

    /// Forgets programmes that ended before `date`, and channels left with none.
    public func prune(before date: Date) {
        for (name, listing) in listings {
            let airings = listing.airings.filter { $0.program.end > date }
            listings[name] = airings.isEmpty ? nil : GuideListing(channel: listing.channel, airings: airings)
        }
    }
}
