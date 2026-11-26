//
//  PlayingProgram.swift
//  Consolation
//
//  The program the picture on screen belongs to, also after rewinding a live stream: the engine says when that
//  picture was broadcast (`PlaybackEngine.playingDate()`), and the program is the one that covers that moment, from
//  the stream's own markers (a Bullpen playlist's `EXT-X-DATERANGE`), else the Live TV guide, else what the Record
//  menu's server says is on. The channel banner and the system's Now Playing show it.
//

import Foundation
import MediaSourceKit
import Observation
import PlaybackKit

@Observable
final class PlayingProgram {
    /// Where a program came from, best first.
    enum Origin: Equatable {
        case stream
        case guide
        case recorder
    }

    /// The program on screen, when one is known.
    private(set) var program: ChannelGuide.Programme?
    private(set) var origin: Origin?
    /// The item it belongs to.
    private(set) var item: PlayingItem?
    /// Called when `program` changes (the system's Now Playing on OS 26 is told, not observed).
    @ObservationIgnored var onChange: () -> Void = {}

    @ObservationIgnored private let session: PlayerSession
    @ObservationIgnored private let guide: GuideModel
    @ObservationIgnored private let recordings: RecordingController
    @ObservationIgnored private var follower: Task<Void, Never>?

    static let interval: Duration = .seconds(5)

    init(session: PlayerSession, guide: GuideModel, recordings: RecordingController) {
        self.session = session
        self.guide = guide
        self.recordings = recordings
    }

    /// Follows the target tile's item for the app's life: while something plays, the program is worked out every
    /// few seconds (and at once after an item change).
    func start() {
        guard follower == nil else { return }
        let session = session
        follower = Task { [weak self] in
            var current: Task<Void, Never>?
            for await item in Observations({ session.item }) {
                current?.cancel()
                current = Task { [weak self] in await self?.follow(item) }
            }
        }
    }

    private func follow(_ playing: PlayingItem?) async {
        guard let playing else {
            set(nil, origin: nil, item: nil)
            return
        }
        while !Task.isCancelled {
            refresh(playing)
            try? await Task.sleep(for: Self.interval)
        }
    }

    /// Works out the program for `playing` now.
    func refresh(_ playing: PlayingItem, now: Date = .now) {
        // A Quick Play URL is live when its stream says so.
        guard let engine = session.engine, playing.isLive || engine.streamInfo.isLive else {
            set(nil, origin: nil, item: playing)
            return
        }
        let date = engine.playingDate() ?? now
        let found = Self.program(at: date, ranges: engine.dateRanges, guide: guideAiring(for: playing, at: date),
                                 recorder: recorderProgram(for: playing))
        set(found?.program, origin: found?.origin, item: playing)
    }

    /// The stream's markers first (Bullpen's program class when it marks programs, else any titled range), then the
    /// guide, then the Record menu's program, each only when it covers `date`.
    static func program(at date: Date, ranges: [PlaybackDateRange], guide: GuideAiring?,
                        recorder: ChannelGuide.Programme?) -> (program: ChannelGuide.Programme, origin: Origin)? {
        let marked = ProgrammeDateRange.programme(in: ranges, at: date, ofClass: BullpenVocabulary.programClass)
            ?? ProgrammeDateRange.programme(in: ranges, at: date)
        if let marked { return (marked, .stream) }
        if let guide, guide.program.start <= date, date < guide.program.end { return (guide.program, .guide) }
        if let recorder, recorder.start <= date, date < recorder.end { return (recorder, .recorder) }
        return nil
    }

    private func guideAiring(for playing: PlayingItem, at date: Date) -> GuideAiring? {
        switch playing {
        case .channel(let channel): guide.airing(on: channel.key, at: date)
        case .media(let media): guide.airing(onItem: media.item, at: date)
        case .url: nil
        }
    }

    /// What the Record menu's server says is on the item it follows.
    private func recorderProgram(for playing: PlayingItem) -> ChannelGuide.Programme? {
        guard recordings.targets[playing.id] != nil else { return nil }
        return recordings.options?.program
    }

    private func set(_ program: ChannelGuide.Programme?, origin: Origin?, item: PlayingItem?) {
        let changed = program != self.program
        if changed { self.program = program }
        if origin != self.origin { self.origin = origin }
        if item != self.item { self.item = item }
        if changed { onChange() }
    }

    /// The program's title for `playing`, when it is the item followed.
    func title(for playing: PlayingItem) -> String? {
        guard playing == item else { return nil }
        return program?.fullTitle
    }
}
