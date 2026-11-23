//
//  TVRecordingTests.swift
//  ConsolationUITests
//
//  The player's Record menu on Apple TV. `-ConsolationTestRecording YES` (Debug builds) makes whatever plays
//  recordable by an in-memory stand-in, so the menu shows over the missing-file stream TVPlayerTests uses: no server,
//  no tuner, no network, and nothing is recorded anywhere.
//

import XCTest

@MainActor
final class TVRecordingTests: TVRemoteTestCase {
    private var recordButton: XCUIElement { app.buttons["player.record"] }
    private var badge: XCUIElement { app.descendants(matching: .any)["player.recordingBadge"] }
    /// The controls hide 3 s after the last input.
    private static let autoHide: TimeInterval = 4

    private func waitForFocusID(_ identifier: String, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while focusedID != identifier {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return true
    }

    /// Select brings up the controls; right moves along them to Record.
    /// Select brings up the controls; right moves along them to Record, just after Mute. A focused menu reports no
    /// identifier of its own on Apple TV, so Record is the unnamed element right of Mute.
    private func focusRecord() -> Bool {
        press(.select)
        guard waitForFocusID("player.playPause") else { return false }
        for _ in 0..<4 where !focusedID.hasPrefix("speaker.") {
            press(.right)
        }
        guard focusedID.hasPrefix("speaker.") else { return false }
        press(.right)
        Self.settle()
        return focusedID.isEmpty
    }

    func testRecordFromTheStartThenStop() {
        launch(["-ConsolationPane", "home", "-ConsolationPlayURL", "file:///ui-test/missing.mp4",
                "-ConsolationTestRecording", "YES"], waitsForPill: false)
        XCTAssertTrue(app.buttons["player.video"].waitForExistence(timeout: 5), "the player opens")
        Thread.sleep(forTimeInterval: Self.autoHide)

        XCTAssertTrue(focusRecord(), "Record is in the control bar, after Mute (focused: \(focusedLabels))")
        XCTAssertEqual(recordButton.label, "Record")
        press(.select)
        XCTAssertTrue(waitForFocus(on: "Record from the Start"),
                      "the menu opens on its first choice (\(focusedLabels))")
        press(.select)
        XCTAssertTrue(badge.waitForExistence(timeout: 3), "REC shows with the controls once it records")
        XCTAssertTrue(focusedID.isEmpty, "focus returns to Record (\(focusedLabels))")
        XCTAssertEqual(recordButton.label, "Recording")

        press(.select)
        XCTAssertTrue(choose("Stop Recording"), "the menu offers Stop Recording (\(focusedLabels))")
        XCTAssertTrue(badge.waitForNonExistence(timeout: 3), "REC goes away once it stops")
        XCTAssertEqual(recordButton.label, "Record")
        assertStillInTheApp("the menu doesn't leave the app")
    }
}
