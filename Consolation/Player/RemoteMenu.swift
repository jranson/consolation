//
//  RemoteMenu.swift
//  Consolation
//
//  Apple TV: the menu a long press of the remote's Select opens over the video. Its rows show only when they apply
//  (Mute or Unmute, Stop Playback and Show or Hide Stats always do), in a fixed order, and act on the target tile:
//  the single stream, or in multi-view the tile in front or with focus. Record leads to a chooser with the Record
//  menu's choices. This file is what the menu holds; RemoteMenuItems.swift attaches it to the video and the tiles.
//

import PlaybackKit
import SwiftUI

/// A row of the long-press menu.
nonisolated enum RemoteMenuRow: String, Hashable, Sendable, CaseIterable {
    case unmuteLogoWatch
    case editLogoWatch
    case editMultiView
    /// Multi-view's "Pause When Not in Focus", for a tile whose video isn't live.
    case pauseOutOfFocus
    case keepPlaying
    case exitMultiView
    case disableCaptions
    case mute
    case unmute
    case stop
    /// Opens the Record chooser; `recording` once the DVR records or has scheduled what plays.
    case record
    case recording
    case showStats
    case hideStats

    var title: String {
        switch self {
        case .unmuteLogoWatch: String(localized: "Unmute Logo Watch")
        case .editLogoWatch: String(localized: "Edit Logo Watch")
        case .editMultiView: String(localized: "Edit Multi-view")
        case .pauseOutOfFocus: String(localized: "Pause When Not in Focus")
        case .keepPlaying: String(localized: "Keep Playing When Not in Focus")
        case .exitMultiView: String(localized: "Exit Multi-view")
        case .disableCaptions: String(localized: "Disable Captions")
        case .mute: String(localized: "Mute")
        case .unmute: String(localized: "Unmute")
        case .stop: String(localized: "Stop Playback")
        case .record: String(localized: "Record")
        case .recording: String(localized: "Recording")
        case .showStats: String(localized: "Show Stats")
        case .hideStats: String(localized: "Hide Stats")
        }
    }

    var systemImage: String {
        switch self {
        case .unmuteLogoWatch: "speaker.wave.2.fill"
        case .editLogoWatch: "slider.horizontal.3"
        case .editMultiView: "square.grid.2x2"
        case .pauseOutOfFocus: "pause.circle"
        case .keepPlaying: "play.circle"
        case .exitMultiView: "rectangle.inset.filled"
        case .disableCaptions: "captions.bubble"
        case .mute: "speaker.slash.fill"
        case .unmute: "speaker.wave.2.fill"
        case .stop: "stop.fill"
        case .record: "record.circle"
        case .recording: "record.circle.fill"
        case .showStats, .hideStats: "chart.bar.xaxis"
        }
    }
}

/// What the menu's rows depend on, for the target tile.
nonisolated struct RemoteMenuState: Equatable, Sendable {
    /// Logo Watch has the sound off now.
    var logoWatchIsMuting = false
    /// What plays has logos saved (its watch may be off).
    var hasLogoWatch = false
    var isMultiView = false
    /// The tile's video can wait (it isn't live), and whether it already pauses when not in focus.
    var canPauseOutOfFocus = false
    var pausesOutOfFocus = false
    /// Captions or subtitles are drawn over the video.
    var captionsAreOn = false
    /// The user's own mute.
    var isMuted = false
    /// A DVR can record what plays.
    var canRecord = false
    /// It records it, or has it scheduled.
    var hasRecording = false
    var statsAreShown = false

    /// The rows that apply, in the menu's order.
    var rows: [RemoteMenuRow] {
        var rows: [RemoteMenuRow] = []
        if logoWatchIsMuting { rows.append(.unmuteLogoWatch) }
        if hasLogoWatch { rows.append(.editLogoWatch) }
        if isMultiView {
            rows.append(.editMultiView)
            if canPauseOutOfFocus { rows.append(pausesOutOfFocus ? .keepPlaying : .pauseOutOfFocus) }
            rows.append(.exitMultiView)
        }
        if captionsAreOn { rows.append(.disableCaptions) }
        rows.append(isMuted ? .unmute : .mute)
        rows.append(.stop)
        if canRecord { rows.append(hasRecording ? .recording : .record) }
        rows.append(statsAreShown ? .hideStats : .showStats)
        return rows
    }
}

/// A row of the menu's Record chooser: the choices of the controls' Record menu.
nonisolated enum RemoteRecordRow: String, Hashable, Sendable, CaseIterable {
    case fromStart
    case fromNow
    case series
    case stop
    case cancel
    case extend
    case serverStream

    var title: String {
        switch self {
        case .fromStart: String(localized: "Record from the Start")
        case .fromNow: String(localized: "Record from Now")
        case .series: String(localized: "Record Series")
        case .stop: String(localized: "Stop Recording")
        case .cancel: String(localized: "Cancel Recording")
        case .extend: String(localized: "Record 30 More Minutes")
        case .serverStream: String(localized: "Watch the Server's Stream")
        }
    }

    var systemImage: String {
        switch self {
        case .fromStart: "record.circle"
        case .fromNow: "smallcircle.filled.circle"
        case .series: "square.stack.3d.down.right"
        case .stop, .cancel: "stop.circle"
        case .extend: "clock.badge.plus"
        case .serverStream: "arrow.triangle.swap"
        }
    }

    /// What the DVR has for what plays.
    enum Status: Hashable, Sendable {
        case none
        case scheduled
        case recording
    }

    /// The chooser's rows.
    /// - Parameter offersServerStream: a tuner's channel is being recorded, so the server's own stream of it would
    ///   free this app's tuner.
    static func rows(status: Status, canRecordProgram: Bool, canRecordSeries: Bool,
                     offersServerStream: Bool) -> [RemoteRecordRow] {
        switch status {
        case .none:
            var rows: [RemoteRecordRow] = canRecordProgram ? [.fromStart] : []
            rows.append(.fromNow)
            if canRecordSeries { rows.append(.series) }
            return rows
        case .scheduled:
            return [.cancel, .extend]
        case .recording:
            return [.stop, .extend] + (offersServerStream ? [.serverStream] : [])
        }
    }
}

extension PlayerSession {
    /// Captions or subtitles are drawn over the target tile.
    var captionsAreOn: Bool {
        if let subtitles = engine as? any SubtitleSelecting, !subtitles.subtitleOptions.isEmpty {
            return subtitles.selectedSubtitleID != nil
        }
        if let captions = engine as? any CaptionProviding {
            return preferences.captionsEnabled && !captions.availableCaptionServices.isEmpty
        }
        return false
    }

    /// Turns them off: the subtitle rendition of AVPlayer content, or the saved preference for live captions.
    func disableCaptions() {
        if let subtitles = engine as? any SubtitleSelecting, !subtitles.subtitleOptions.isEmpty {
            subtitles.selectSubtitle(id: nil)
        } else {
            preferences.captionsEnabled = false
        }
    }
}
