//
//  LogoWatchMachine.swift
//  PlaybackKit
//
//  When Logo Watch mutes: after the break signal has held for `muteAfter` seconds of the stream's own time, and back
//  on once it has been gone for `unmuteAfter`. The delays keep a replay wipe that hides the logo for a moment from
//  dropping the sound. A mute never lasts longer than `longestMute`; after that, and after the user unmutes by hand,
//  the watch stands down until the break is over. Times are media time, so a pause never counts.
//

import CoreMedia
import Foundation

nonisolated public struct LogoWatchMachine: Sendable, Equatable {
    public struct Settings: Sendable, Equatable {
        public var muteAfter = 1.5
        public var unmuteAfter = 1.0
        public var longestMute = 360.0

        public init() {}
    }

    public enum State: Sendable, Equatable {
        case watching
        /// The break signal began at `since`.
        case breakPending(since: Double)
        case muted
        /// Muted; the break signal went away at `since`.
        case returnPending(since: Double)
        /// Standing down for this break (the user's unmute, or the longest mute); `clearSince` is when the break
        /// signal went away.
        case suspended(clearSince: Double?)
    }

    public enum Event: Sendable, Equatable {
        case muted
        case unmuted
        /// Unmuted because the mute lasted `longestMute`.
        case longestMuteReached
    }

    public let settings: Settings
    public private(set) var state = State.watching
    private var lastTime: Double?
    private var mutedFor = 0.0

    public init(settings: Settings = Settings()) {
        self.settings = settings
    }

    /// The sound should be off.
    public var isMuted: Bool {
        switch state {
        case .muted, .returnPending: true
        case .watching, .breakPending, .suspended: false
        }
    }

    /// Takes one sample's verdict at media time `time` (seconds). Returns what changed, if anything.
    public mutating func ingest(isBreak: Bool, at time: Double) -> Event? {
        let step = lastTime.map { time - $0 } ?? 0
        lastTime = time
        // A seek or a gap in the stream: what was pending starts counting again from here.
        if step < 0 || step > Self.longestStep { restartPending(at: time) }
        if isMuted { mutedFor += min(max(step, 0), Self.longestStep) }
        return isMuted ? stepMuted(isBreak: isBreak, at: time) : stepSounding(isBreak: isBreak, at: time)
    }

    private mutating func stepSounding(isBreak: Bool, at time: Double) -> Event? {
        switch state {
        case .watching:
            if isBreak { state = .breakPending(since: time) }
        case .breakPending(let since):
            if !isBreak {
                state = .watching
            } else if time - since >= settings.muteAfter {
                state = .muted
                mutedFor = 0
                return .muted
            }
        case .suspended(let clearSince):
            if isBreak {
                state = .suspended(clearSince: nil)
            } else if let clearSince {
                if time - clearSince >= settings.unmuteAfter { state = .watching }
            } else {
                state = .suspended(clearSince: time)
            }
        case .muted, .returnPending:
            break
        }
        return nil
    }

    private mutating func stepMuted(isBreak: Bool, at time: Double) -> Event? {
        if mutedFor >= settings.longestMute {
            state = .suspended(clearSince: nil)
            return .longestMuteReached
        }
        switch state {
        case .muted:
            if !isBreak { state = .returnPending(since: time) }
        case .returnPending(let since):
            if isBreak {
                state = .muted
            } else if time - since >= settings.unmuteAfter {
                state = .watching
                return .unmuted
            }
        case .watching, .breakPending, .suspended:
            break
        }
        return nil
    }

    /// The user unmuted (or changed the sound) by hand: stand down until this break is over.
    public mutating func override() -> Event? {
        let wasMuted = isMuted
        switch state {
        case .watching, .suspended: return nil
        case .breakPending, .muted, .returnPending: state = .suspended(clearSince: nil)
        }
        return wasMuted ? .unmuted : nil
    }

    /// Samples further apart than this aren't consecutive.
    static let longestStep = 3.0

    private mutating func restartPending(at time: Double) {
        switch state {
        case .breakPending: state = .breakPending(since: time)
        case .returnPending: state = .returnPending(since: time)
        case .suspended(let clearSince): if clearSince != nil { state = .suspended(clearSince: time) }
        case .watching, .muted: break
        }
    }
}

/// Templates and a machine together: one channel's watch. Feed it every `FrameTapSample` of `request`.
nonisolated public struct LogoWatcher: Sendable {
    public let templates: [LogoTemplate]
    public private(set) var machine: LogoWatchMachine
    /// The last sample's reading per template (a trace).
    public private(set) var readings: [LogoMatcher.Reading] = []
    /// Whether each logo shows, as far as the pictures have said; nil until one has.
    public private(set) var shown: [Bool?]
    /// Per logo: the samples left for a second picture to confirm that a logo that was gone is back; 0 when no
    /// picture has said so.
    private var awaiting: [Int]
    /// Per logo: how many samples in a row it has been gone.
    private var goneFor: [Int]

    public init(templates: [LogoTemplate], settings: LogoWatchMachine.Settings = .init()) {
        self.templates = templates
        machine = LogoWatchMachine(settings: settings)
        shown = Array(repeating: nil, count: templates.count)
        awaiting = Array(repeating: 0, count: templates.count)
        goneFor = Array(repeating: 0, count: templates.count)
    }

    /// The templates' boxes, twice a second.
    public var request: FrameTapRequest {
        FrameTapRequest(regions: templates.map(\.region), samplesPerSecond: 2, margin: LogoDetector.padding)
    }

    public var isMuted: Bool { machine.isMuted }

    public mutating func ingest(_ sample: FrameTapSample) -> LogoWatchMachine.Event? {
        guard sample.patches.count == templates.count, !templates.isEmpty else { return nil }
        readings = zip(sample.patches, templates).map {
            LogoMatcher.reading(of: $0, frameSize: sample.frameSize, template: $1)
        }
        for index in templates.indices { read(index) }
        return machine.ingest(isBreak: Self.isBreak(templates, shown), at: sample.presentationTime.seconds)
    }

    public mutating func override() -> LogoWatchMachine.Event? {
        machine.override()
    }

    /// Takes the last reading of one logo. A logo that has been gone a while (a break) is back only once a second
    /// picture says so too: one commercial picture in a few hundred has enough edges in the logo's place to read
    /// as the logo, and the busy pictures after it would keep that answer. Pictures too busy to tell by don't
    /// count against the first one, for `confirmSpan` samples. A logo gone only a moment (a replay wipe) is back
    /// at the first picture that shows it.
    private mutating func read(_ index: Int) {
        let (reading, template) = (readings[index], templates[index])
        guard shown[index] == false else {
            shown[index] = Self.isShown(reading, template: template, wasShown: shown[index])
            awaiting[index] = 0
            goneFor[index] = shown[index] == false ? 1 : 0
            return
        }
        goneFor[index] += 1
        if Self.isShown(reading, template: template, wasShown: false) == true {
            if awaiting[index] > 0 || goneFor[index] <= Self.briefSpan { shown[index] = true }
            awaiting[index] = shown[index] == true ? 0 : Self.confirmSpan
        } else {
            awaiting[index] = reading.isBusy ? max(0, awaiting[index] - 1) : 0
        }
    }

    /// How many samples (2 s) a logo's return may wait for the picture that confirms it.
    static let confirmSpan = 4
    /// A logo gone for no more samples than this (3 s) needs no second picture to be back.
    static let briefSpan = 6

    /// A logo that shows keeps showing down to this share of its threshold, so one near the line doesn't flicker.
    static let stayShare = 0.6

    /// Whether the logo shows in a picture that read `reading`. The bar depends on what the pictures said before:
    /// a logo that shows stays down to `stayShare` of its threshold, and one that is gone comes back only at the
    /// template's `returnThreshold`, above what a commercial's own edges mostly reach in its place (and then only
    /// once a second picture agrees, see `read`); in between, the answer stays what it was. Over a busy background a low contrast decides nothing either (a translucent
    /// logo's edges drown in a crowd's).
    static func isShown(_ reading: LogoMatcher.Reading, template: LogoTemplate, wasShown: Bool?) -> Bool? {
        switch wasShown {
        case true?:
            if reading.contrast >= template.threshold * stayShare { return true }
        case false?:
            return reading.contrast >= template.returnThreshold
        case nil:
            if reading.contrast >= template.threshold { return true }
        }
        return reading.isBusy ? wasShown : false
    }

    /// A break: none of the logos that mark the program shows, or a break graphic does. A logo nothing is known
    /// about yet (nil) doesn't make a break either way.
    static func isBreak(_ templates: [LogoTemplate], _ shown: [Bool?]) -> Bool {
        var marksProgram = false
        var programShows = false
        for (template, isShown) in zip(templates, shown) {
            switch template.polarity {
            case .muteWhenAbsent:
                marksProgram = true
                if isShown != false { programShows = true }
            case .muteWhenPresent:
                if isShown == true { return true }
            }
        }
        return marksProgram && !programShows
    }
}
