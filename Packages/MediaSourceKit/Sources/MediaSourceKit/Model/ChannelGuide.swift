import Foundation

/// What a live channel shows now and next, from a source's guide data (Bullpen's `onNow` and `upNext`). The times
/// are absolute, so a list left open works out what is on at any moment, also after the programme it was read with
/// has ended.
public nonisolated struct ChannelGuide: Hashable, Codable, Sendable {
    public nonisolated struct Programme: Hashable, Codable, Sendable {
        /// The show or series ("College Football", "Jeopardy!").
        public var title: String
        /// The episode's own title, when it differs from the show's ("Texas-El Paso at Air Force").
        public var episodeTitle: String?
        public var start: Date
        public var end: Date

        public init(title: String, episodeTitle: String? = nil, start: Date, end: Date) {
            self.title = title
            self.episodeTitle = episodeTitle == title ? nil : episodeTitle
            self.start = start
            self.end = end
        }

        /// "College Football: Texas-El Paso at Air Force", or the show alone.
        public var fullTitle: String {
            episodeTitle.map { "\(title): \($0)" } ?? title
        }

        /// How far through the programme `date` is, 0...1.
        public func fraction(at date: Date) -> Double {
            let length = end.timeIntervalSince(start)
            guard length > 0 else { return 0 }
            return min(max(date.timeIntervalSince(start) / length, 0), 1)
        }

        /// The time left at `date`, never negative and never more than the programme's length.
        public func remaining(at date: Date) -> Duration {
            let left = min(end.timeIntervalSince(date), end.timeIntervalSince(start))
            return .seconds(max(0, left.rounded()))
        }
    }

    /// What is on and what follows, at `date`.
    public nonisolated struct Slot: Hashable, Sendable {
        public var now: Programme
        public var next: Programme?
    }

    public var onNow: Programme?
    public var upNext: Programme?

    public init(onNow: Programme? = nil, upNext: Programme? = nil) {
        self.onNow = onNow
        self.upNext = upNext
    }

    /// The programme on at `date` and the one after it. Once `onNow` has ended, `upNext` is on and nothing is known
    /// after it; once both have ended, nil. A clock running behind the guide still shows `onNow`.
    public func slot(at date: Date) -> Slot? {
        if let onNow, date < onNow.end {
            return Slot(now: onNow, next: upNext.flatMap { $0.end > onNow.end ? $0 : nil })
        }
        if let upNext, date < upNext.end { return Slot(now: upNext, next: nil) }
        return nil
    }

    /// Nil when neither programme is known.
    var nilIfEmpty: ChannelGuide? {
        onNow == nil && upNext == nil ? nil : self
    }
}
