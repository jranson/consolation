//
//  PlayerSessionChrome.swift
//  Consolation
//
//  The player's auto-hiding controls and the channel banner.
//

import Foundation
import PlaybackKit

/// What of the controls shows, and what in them takes focus.
@Observable
final class PlayerChromeState {
    /// The timeline shows alone, without the buttons: as a stream starts playing, and on Apple TV for a touch resting
    /// on the remote.
    var timelineOnly = false
    /// Apple TV: the timeline was asked to take focus (Play/Pause, a resting touch); the scrubber takes it and
    /// clears this.
    var timelineFocusRequested = false
    /// The player opened before its stream played: the timeline shows once it does.
    @ObservationIgnored var showsWhenPlaying = false
}

extension PlayerSession {
    static let chromeAutoHide: Duration = .seconds(3)
    /// How long the timeline a resting touch brought up stays after the last move on it.
    static let peekAutoHide: Duration = .seconds(5)
    static let digitCommitDelay: Duration = .milliseconds(1_500)
    static let bannerDuration: Duration = .seconds(4)
    /// How long the controls stay up while one of their menus is open: time to read it and choose. A menu closes with
    /// the controls; this is a longer wait rather than a pin, in case a menu's closing is ever missed.
    static let menuAutoHide: Duration = .seconds(15)

    /// Apple TV: the controls stay up while focus is in them (no auto-hide). `timelineOnly`: the timeline alone has
    /// focus, and goes again a few seconds after the last move on it.
    func pinControls(timelineOnly: Bool = false) {
        chromeTask?.cancel()
        chrome.timelineOnly = timelineOnly
        controlsPinned = true
        controlsVisible = true
        if timelineOnly { scheduleHide(after: Self.peekAutoHide) }
    }

    /// Apple TV: a touch resting on the remote's clickpad shows the timeline alone, with focus, ready to scrub.
    func peekTimeline() {
        guard isActive, !isMultiView, !controlsPinned, !controlsVisible || chrome.timelineOnly,
              engine?.timeline() != nil else { return }
        pinControls(timelineOnly: true)
        chrome.timelineFocusRequested = true
    }

    /// The player came on screen: its timeline shows for a moment, once the stream plays.
    func showControlsOnArrival() {
        guard let engine, tunerReleased || engine.state == .playing || engine.state == .paused else {
            chrome.showsWhenPlaying = isActive
            return
        }
        showTimelineBriefly()
    }

    /// The stream the player opened with began to play.
    func playbackStarted() {
        guard chrome.showsWhenPlaying else { return }
        chrome.showsWhenPlaying = false
        if isFullScreen { showTimelineBriefly() }
    }

    /// Apple TV: the timeline alone (the buttons take a Select first, which brings them). Elsewhere the controls,
    /// which a click or a tap can use at once.
    private func showTimelineBriefly() {
        #if os(tvOS)
        guard !isMultiView, !controlsVisible else { return }
        chrome.timelineOnly = true
        controlsVisible = true
        scheduleHide(after: Self.chromeAutoHide)
        #else
        showControlsBriefly()
        #endif
    }

    /// Apple TV: focus left the controls; they hide on their own again.
    func unpinControls() {
        controlsPinned = false
    }

    /// Apple TV: Back in the controls hides them at once.
    func hideControls() {
        chromeTask?.cancel()
        controlsPinned = false
        controlsVisible = false
    }

    /// Playback stopped: nothing of the last stream's chrome carries over to the next. A pin left behind (Stop with
    /// focus in the controls) kept the next stream's controls up for good, with the video unable to take focus.
    func resetChrome() {
        chromeTask?.cancel()
        bannerTask?.cancel()
        controlsVisible = false
        controlsPinned = false
        bannerVisible = false
        chrome.timelineFocusRequested = false
        chrome.showsWhenPlaying = false
        jumps.clear()
    }

    /// Left or right on the video, or ← and → on a keyboard (`seconds` negative goes back), where the stream can seek
    /// that way.
    func jump(by seconds: Double) {
        guard !isMultiView, let engine else { return }
        jumps.jump(engine, by: seconds)
    }

    /// Apple TV: shows the controls and moves focus into them.
    func requestControlsFocus() {
        controlsFocusRequest += 1
    }

    /// A Play/Pause from the remote or the system's remote commands may belong to something over the player (Logo
    /// Watch's box, which it confirms): true when it was taken there, and playback must be left alone.
    func remotePlayPauseIsTaken() -> Bool {
        playPauseTaker?() == true
    }

    /// Apple TV's Play/Pause in the player: pause or play, and bring up the controls with focus on the timeline, ready
    /// to scrub; without a timeline (a stream that can't seek), on Play/Pause.
    func playPauseFromRemote() {
        guard !remotePlayPauseIsTaken() else { return }
        togglePause()
        guard engine?.timeline() != nil else {
            requestControlsFocus()
            return
        }
        pinControls()
        chrome.timelineFocusRequested = true
    }

    /// One of the controls' menus (Record, More) was opened: keep the controls, and so the menu, up while choosing.
    func showControlsForMenu() {
        showControlsBriefly(for: Self.menuAutoHide)
    }

    func showControlsBriefly(for duration: Duration = PlayerSession.chromeAutoHide) {
        #if os(tvOS)
        // Apple TV multi-view: the bar comes only with Select on the front tile, which also moves focus into it; up
        // on its own it would take the remote's input from the tiles.
        if isMultiView, !controlsVisible { return }
        #endif
        if !controlsVisible { chrome.timelineOnly = false }
        controlsVisible = true
        chromeTask?.cancel()
        // Pinned (focus is in them): a press there must not start the auto-hide. The timeline alone never stays.
        if controlsPinned {
            if chrome.timelineOnly { scheduleHide(after: Self.peekAutoHide) }
            return
        }
        scheduleHide(after: duration)
    }

    private func scheduleHide(after duration: Duration) {
        chromeTask?.cancel()
        chromeTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self else { return }
            // Pinned here means the timeline alone, with focus: its pin goes with it.
            if controlsPinned { hideControls() } else { controlsVisible = false }
        }
    }

    func flashBanner() {
        guard currentChannel != nil else { return }
        bannerVisible = true
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: Self.bannerDuration)
            guard !Task.isCancelled else { return }
            self?.bannerVisible = false
        }
    }
}
