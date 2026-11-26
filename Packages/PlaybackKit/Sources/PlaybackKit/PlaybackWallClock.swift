//
//  PlaybackWallClock.swift
//  PlaybackKit
//
//  When the picture on screen was broadcast, so a host can say which programme it belongs to even after rewinding a
//  live stream: the stream's own clock where it has one (HLS `EXT-X-PROGRAM-DATE-TIME`), otherwise the time now less
//  how far playback trails the live edge. HLS streams can also mark programmes on that clock (`EXT-X-DATERANGE`),
//  which the AVPlayer engine collects as `PlaybackDateRange`s.
//

import Foundation

/// A stretch of wall-clock time a stream marks, with the packager's own attributes (`X-TITLE`, `X-CRID`,
/// `DURATION`, `PLANNED-DURATION`), as the stream gave them.
nonisolated public struct PlaybackDateRange: Hashable, Sendable, Identifiable {
    /// The tag's `ID`.
    public var id: String
    /// The tag's `CLASS`.
    public var rangeClass: String?
    public var start: Date
    /// `END-DATE`, when the stream gave one.
    public var end: Date?
    public var attributes: [String: String]

    public init(id: String, rangeClass: String? = nil, start: Date, end: Date? = nil,
                attributes: [String: String] = [:]) {
        self.id = id
        self.rangeClass = rangeClass
        self.start = start
        self.end = end
        self.attributes = attributes
    }
}

public extension PlaybackEngine {
    /// Live content: the time now less how far playback trails the live edge. Nil for anything else, or before the
    /// timeline is known.
    func estimatedPlayingDate(now: Date = .now) -> Date? {
        guard let timeline = timeline(), timeline.isLive else { return nil }
        return now.addingTimeInterval(-timeline.remaining)
    }

    // Defaults for engines without a stream clock or date ranges.
    func playingDate() -> Date? { estimatedPlayingDate() }
    var dateRanges: [PlaybackDateRange] { [] }
}
