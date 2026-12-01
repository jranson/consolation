//
//  PlayerControls.swift
//  Consolation
//
//  The player's controls: for live content the program on screen (also after rewinding), one row of buttons, then
//  the timeline below it. The buttons, in order: Back 10 s, Play/Pause,
//  Forward 30 s (only with more than 30 s to the live edge or the end), Go to Live (live content behind its live edge
//  only), Stop, Mute, Record (a server's live channel its DVR can record), Full Screen (not on Apple TV, where
//  every app fills the screen), and "More" (captions, audio track, Logo Watch, multi-view and the rest). In multi-view
//  they act on the target tile (the front or focused one). As a stream starts on Apple TV, and for a touch resting on
//  its remote, the timeline shows alone (`PlayerChromeState.timelineOnly`).
//

import MediaSourceKit
import PlaybackKit
import PlayerKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A button of the controls, for Apple TV's focus: Select brings the controls up with focus on the one that had it
/// last.
enum PlayerControlID: Hashable {
    case retry, back, playPause, forward, goToLive, stop, mute, record, more
}

struct PlayerControls: View {
    @Environment(PlayerSession.self) private var session
    @Environment(ShellModel.self) private var shell
    /// Apple TV: which button has focus.
    var focus: FocusState<PlayerControlID?>.Binding?

    /// How often the timeline (and the buttons that depend on it) is read while the controls are up.
    static let refreshInterval = 0.5
    static let backStep = -10.0
    static let forwardStep = 30.0

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.refreshInterval)) { _ in
            let timeline = session.engine?.timeline()
            let timelineOnly = session.chrome.timelineOnly
            // The timeline alone, for a stream that has none: nothing.
            if !timelineOnly || timeline != nil {
                VStack(spacing: 12) {
                    if !timelineOnly {
                        if timeline?.isLive == true { ProgramLine() }
                        buttons(timeline)
                    }
                    if let timeline {
                        PlayerTimelineRow(timeline: timeline, onSeek: { position in
                            session.engine?.seek(toPosition: position)
                            session.showControlsBriefly()
                        }, onActivity: { session.showControlsBriefly() })
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .frame(maxWidth: Self.maxWidth)
                .glassEffect(.regular, in: .rect(cornerRadius: 28))
                .padding(.bottom, 28)
                .padding(.horizontal, 40)
            }
        }
    }

    #if os(tvOS)
    static let maxWidth: CGFloat = 1_300
    #else
    static let maxWidth: CGFloat = 760
    #endif

    private func buttons(_ timeline: PlaybackTimeline?) -> some View {
        HStack(spacing: PlayerControlMetrics.spacing) {
            if timeline != nil {
                controlButton("gobackward.10", label: "Back 10 Seconds", id: .back) { skip(Self.backStep) }
            }
            playPauseOrRetry
            if let timeline, timeline.remaining > Self.forwardStep {
                controlButton("goforward.30", label: "Forward 30 Seconds", id: .forward) { skip(Self.forwardStep) }
            }
            if let timeline, timeline.isLive, !timeline.isAtLiveEdge {
                controlButton("forward.end.fill", label: "Go to Live", id: .goToLive) { goToLive(timeline) }
                    .accessibilityIdentifier("player.goToLive")
            }
            controlButton("stop.fill", label: "Stop", id: .stop) { session.stop() }
                .accessibilityIdentifier("player.stop")
            controlButton(isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: isMuted ? "Unmute" : "Mute",
                          id: .mute) { session.toggleMute() }
                .accessibilityIdentifier("player.mute")
            RecordMenu().modifier(ControlFocus(binding: focus, id: .record))
            #if !os(tvOS)
            fullScreenButton
            #endif
            PlayerMoreMenu().equatable().modifier(ControlFocus(binding: focus, id: .more))
        }
    }

    /// Play/Pause, or on Apple TV Retry when the stream failed (the error card's Retry sits inside the video's
    /// Select target there).
    @ViewBuilder private var playPauseOrRetry: some View {
        #if os(tvOS)
        if case .failed = session.engine?.state {
            controlButton("arrow.clockwise", label: "Retry", id: .retry) { session.retry() }
        }
        #endif
        controlButton(isPaused ? "play.fill" : "pause.fill", label: isPaused ? "Play" : "Pause", id: .playPause) {
            session.togglePause()
        }
        .accessibilityIdentifier("player.playPause")
    }

    #if !os(tvOS)
    /// The Mac: the window's full screen. iPad and iPhone are already full screen, so this fills the screen with
    /// the picture instead (Zoom to Fill, cropping the edges) or fits it again.
    @ViewBuilder private var fullScreenButton: some View {
        #if os(macOS)
        controlButton("arrow.up.left.and.arrow.down.right", label: "Full Screen") {
            NSApp.keyWindow?.toggleFullScreen(nil)
            session.showControlsBriefly()
        }
        #else
        controlButton(shell.fillsView ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                      label: shell.fillsView ? "Fit to Screen" : "Zoom to Fill") {
            shell.fillsView.toggle()
            session.setFillsView(shell.fillsView, in: shell.id)
            session.showControlsBriefly()
        }
        #endif
    }
    #endif

    private var isPaused: Bool {
        session.tunerReleased || session.engine?.state == .paused
    }

    private var isMuted: Bool { session.engine?.isMuted ?? false }

    private func skip(_ seconds: Double) {
        session.engine?.skip(by: seconds)
        session.showControlsBriefly()
    }

    private func goToLive(_ timeline: PlaybackTimeline) {
        if let live = session.liveControls {
            live.jumpToLive()
        } else {
            session.engine?.seek(toPosition: timeline.range.upperBound)
        }
        session.showControlsBriefly()
    }

    private func controlButton(_ symbol: String, label: String, id: PlayerControlID? = nil,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PlayerControlIcon(systemName: symbol)
        }
        .playerControlStyle()
        .help(label)
        .accessibilityLabel(label)
        .modifier(ControlFocus(binding: focus, id: id))
    }
}

/// `.focused(binding, equals: id)` when there are both.
private struct ControlFocus: ViewModifier {
    let binding: FocusState<PlayerControlID?>.Binding?
    let id: PlayerControlID?

    func body(content: Content) -> some View {
        if let binding, let id { content.focused(binding, equals: id) } else { content }
    }
}

/// "Example Show: The Second One · 8:00 – 9:00 PM", for the program the picture on screen belongs to.
private struct ProgramLine: View {
    @Environment(PlayerSession.self) private var session
    @Environment(PlayingProgram.self) private var playing

    var body: some View {
        if let item = session.item, playing.item == item, let program = playing.program {
            HStack(spacing: 6) {
                Text(program.fullTitle).fontWeight(.semibold).lineLimit(1)
                Text(times(program)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("player.program")
        }
    }

    private func times(_ program: ChannelGuide.Programme) -> String {
        let style = Date.FormatStyle.dateTime.hour().minute()
        return "\(program.start.formatted(style)) – \(program.end.formatted(style))"
    }
}
