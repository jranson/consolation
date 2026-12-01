//
//  TVPlayerTests.swift
//  ConsolationUITests
//
//  The full-screen player with the Siri Remote: Back reaching the pill while a stream plays with its controls hidden,
//  and Select bringing up the control bar with focus in it. The "stream" is a local file that doesn't exist: the
//  session runs, but nothing touches the network or a tuner. Select here only shows the controls; no test presses
//  Select on a control.
//

import XCTest

@MainActor
final class TVPlayerTests: TVRemoteTestCase {
    /// The controls (and with them the pill) hide 3 s after the last input.
    private static let autoHide: TimeInterval = 4

    private func launchInThePlayer() {
        launch(["-ConsolationPane", "home", "-ConsolationPlayURL", "file:///ui-test/missing.mp4"], waitsForPill: false)
        XCTAssertTrue(app.buttons["player.video"].waitForExistence(timeout: 5), "the player opens")
    }

    private func waitForFocusID(_ identifier: String, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while focusedID != identifier {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return true
    }

    func testBackWhilePlayingWithHiddenControlsFocusesThePill() {
        launchInThePlayer()
        Thread.sleep(forTimeInterval: Self.autoHide)
        XCTAssertFalse(app.buttons["player.playPause"].exists, "the controls have hidden")
        press(.menu)
        XCTAssertTrue(waitForFocusID("pill.nowPlaying"),
                      "Back brings the pill and focuses Now Playing's item (focused: \(focusedLabels))")
    }

    /// The buttons don't come on their own: not while the stream is still opening (only the timeline shows, once it
    /// plays), and not when the player opens again from the menu. The video keeps focus.
    func testTheButtonsStayAwayUntilSelect() {
        launchInThePlayer()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.buttons["player.playPause"].exists, "no buttons as the stream opens")
        press(.menu)
        XCTAssertTrue(waitForFocusID("pill.nowPlaying"), "Back opens the menu (focused: \(focusedLabels))")
        press(.select)
        XCTAssertTrue(waitForFocusID("player.video"), "choosing Now Playing focuses the video (\(focusedLabels))")
        XCTAssertFalse(app.buttons["player.playPause"].exists, "still no buttons")
        assertFocus("player.video", "the video keeps focus")
    }

    /// Select brings the controls back with focus on the button that had it last, so two presses of Select mute and
    /// unmute. No Select is pressed on a control here.
    func testSelectReturnsToTheLastFocusedControl() {
        launchInThePlayer()
        Thread.sleep(forTimeInterval: Self.autoHide)
        press(.select)
        XCTAssertTrue(waitForFocusID("player.playPause"), "the controls open on Play/Pause (\(focusedLabels))")
        for _ in 0..<4 where focusedID != "player.mute" { press(.right) }
        assertFocus("player.mute", "right reaches Mute")
        XCTAssertFalse(app.descendants(matching: .any)["player.fullScreen"].exists, "Apple TV has no Full Screen")
        XCTAssertFalse(app.buttons["player.addTile"].exists, "nor a multi-view button")

        press(.menu)
        XCTAssertTrue(app.buttons["player.playPause"].waitForNonExistence(timeout: 2), "Back hides the controls")
        XCTAssertTrue(waitForFocusID("player.video"), "focus returns to the video (\(focusedLabels))")
        press(.select)
        XCTAssertTrue(waitForFocusID("player.mute"), "Select returns to Mute (\(focusedLabels))")
    }

    /// Left and right on a stream that can't seek do nothing: no pill, no controls, focus stays on the video.
    func testLeftAndRightDoNothingWhereTheStreamCantSeek() {
        launchInThePlayer()
        Thread.sleep(forTimeInterval: Self.autoHide)
        press(.right)
        press(.left)
        XCTAssertFalse(app.descendants(matching: .any)["player.jump"].exists, "no jump pill")
        XCTAssertFalse(app.buttons["player.playPause"].exists, "the controls stay hidden")
        assertFocus("player.video", "the video keeps focus")
    }

    func testSelectShowsTheControlsWithFocusAndBackHidesThem() {
        launchInThePlayer()
        Thread.sleep(forTimeInterval: Self.autoHide)
        assertFocus("player.video", "the video has focus while the controls are hidden")

        press(.select)
        XCTAssertTrue(waitForFocusID("player.playPause"),
                      "Select brings up the controls with focus on Play/Pause (focused: \(focusedLabels))")
        Thread.sleep(forTimeInterval: Self.autoHide)
        XCTAssertTrue(app.buttons["player.playPause"].exists, "the controls stay up while focus is in them")
        press(.right)
        XCTAssertFalse(focusedIsInPill, "right moves along the control bar (focused: \(focusedLabels))")

        press(.menu)
        XCTAssertTrue(waitForFocusID("player.video"), "Back hides the controls and returns to the video")
        XCTAssertTrue(app.buttons["player.playPause"].waitForNonExistence(timeout: 2), "the controls are gone")

        press(.menu)
        XCTAssertTrue(waitForFocusID("pill.nowPlaying"), "Back again goes to the pill (focused: \(focusedLabels))")
    }
}
