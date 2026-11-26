import Foundation
import HTTPMPEG2Kit

/// One programme on a channel's schedule, as a guide shows it: what it is, when it airs, and what a DVR can do
/// with it.
public nonisolated struct GuideAiring: Hashable, Sendable, Codable, Identifiable {
    /// Unique within its channel's listing (the provider's own ID for the airing, else its start time).
    public var id: String
    public var program: ChannelGuide.Programme
    /// A sentence or two about it.
    public var summary: String?
    public var seasonNumber: Int?
    public var episodeNumber: Int?
    /// A first run, when the provider says so.
    public var isNew: Bool
    /// The provider's handle to record this airing (`LibraryServerSource.recordAlternative(_:key:)`); nil when
    /// nothing can record it. Opaque to the app.
    public var recordHandle: String?
    /// The handle also makes a series rule (`recordSeries(airing:key:)`).
    public var canRecordSeries: Bool
    /// The DVR's recording of it while one is scheduled or under way (`RecordingStatus.id`).
    public var recordingID: String?

    public init(id: String, program: ChannelGuide.Programme, summary: String? = nil, seasonNumber: Int? = nil,
                episodeNumber: Int? = nil, isNew: Bool = false, recordHandle: String? = nil,
                canRecordSeries: Bool = false, recordingID: String? = nil) {
        self.id = id
        self.program = program
        self.summary = summary
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.isNew = isNew
        self.recordHandle = recordHandle
        self.canRecordSeries = canRecordSeries
        self.recordingID = recordingID
    }

    /// "S1 E8", "E8", or nil.
    public var episodeLabel: String? {
        switch (seasonNumber, episodeNumber) {
        case let (season?, episode?): "S\(season) E\(episode)"
        case let (nil, episode?): "E\(episode)"
        default: nil
        }
    }
}

/// One channel's schedule in a guide window.
public nonisolated struct GuideListing: Hashable, Sendable, Codable {
    /// The tuner channel it describes (lineup source and guide number), when the provider knows them.
    public var channel: ChannelKey?
    /// The provider's own live channel, when it plays the channel itself.
    public var item: MediaItemID?
    /// In start order, without overlaps.
    public var airings: [GuideAiring]

    public init(channel: ChannelKey? = nil, item: MediaItemID? = nil, airings: [GuideAiring]) {
        self.channel = channel
        self.item = item
        self.airings = GuideListing.tidied(airings)
    }

    /// Sorted by start, dropping an airing that starts before the one before it has ended (a provider's stale
    /// duplicate).
    static func tidied(_ airings: [GuideAiring]) -> [GuideAiring] {
        var tidy: [GuideAiring] = []
        for airing in airings.sorted(by: { $0.program.start < $1.program.start }) {
            if let last = tidy.last, airing.program.start < last.program.end { continue }
            tidy.append(airing)
        }
        return tidy
    }

    /// The airing on at `date`.
    public func airing(at date: Date) -> GuideAiring? {
        airings.first { $0.program.start <= date && date < $0.program.end }
    }

    /// The airings that overlap `start ..< end`.
    public func airings(from start: Date, to end: Date) -> [GuideAiring] {
        airings.filter { $0.program.end > start && $0.program.start < end }
    }
}

/// What a guide provider knows about a stretch of time.
public nonisolated struct GuideWindow: Hashable, Sendable {
    public var start: Date
    public var end: Date
    public var listings: [GuideListing]

    public init(start: Date, end: Date, listings: [GuideListing]) {
        self.start = start
        self.end = end
        self.listings = listings
    }

    /// The listing for a tuner channel; the lineup source compares without case.
    public func listing(for channel: ChannelKey) -> GuideListing? {
        listings.first { listing in
            guard let key = listing.channel else { return false }
            return key.guideNumber == channel.guideNumber
                && key.source.caseInsensitiveCompare(channel.source) == .orderedSame
        }
    }
}
