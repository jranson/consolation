//
//  TVMultiViewHintTests.swift
//  ConsolationUITests
//
//  Apple TV's multi-view hint at the bottom center: it shows while something plays and focus is on something that
//  would play, and never on a shelf placeholder or with the menu open. Select is never pressed here.
//

import XCTest

@MainActor
final class TVMultiViewHintTests: TVRemoteTestCase {
    private var hint: XCUIElement { app.descendants(matching: .any)["multiview.hint"] }
    private var miniPlayer: XCUIElement { app.descendants(matching: .any)["player.mini"] }

    /// Playing in the mini player with Home's only shelf empty: its placeholder doesn't play, so there's no hint.
    func testNoHintOnAShelfPlaceholder() throws {
        // A local file that doesn't exist: no network, never a tuner, but the session (and the mini player) runs.
        try launchWithOnlyRecentRecordings(["-ConsolationPlayURL", "file:///ui-test/missing.mp4",
                                            "-ConsolationKeepPane", "YES"])
        XCTAssertTrue(miniPlayer.waitForExistence(timeout: 10), "the mini player shows what plays")
        press(.right)
        assertFocus("home.etagere", "right enters Home's Etagere")
        XCTAssertFalse(hint.exists, "a placeholder doesn't play, so no hint")
    }

    /// A Quick Play history entry with focus while one stream plays: "Start Multi-View"; the menu hides it.
    func testHintOnAQuickPlayEntry() throws {
        guard let url = ProcessInfo.processInfo.environment["CONSOLATION_UI_NETWORK_URL"] else {
            throw XCTSkip("set CONSOLATION_UI_NETWORK_URL to an on-demand stream")
        }
        launch(["-ConsolationPane", "quickPlay", "-ConsolationPlayURL", url, "-ConsolationKeepPane", "YES"])
        XCTAssertTrue(app.buttons["quickPlay.historyItem"].firstMatch.waitForExistence(timeout: 15),
                      "the stream is in the history")
        XCTAssertFalse(hint.exists, "no hint on the URL field")
        press(.down)
        XCTAssertTrue(hint.waitForExistence(timeout: 3), "the hint shows on the entry (\(focusedLabels))")
        XCTAssertTrue(hint.label.contains("Start Multi-View"), "one stream plays: \(hint.label)")
        press(.menu)
        XCTAssertTrue(hint.waitForNonExistence(timeout: 3), "the open menu hides the hint")
    }
}
