//
//  TVGuideTests.swift
//  ConsolationUITests
//
//  The Live TV guide on Apple TV: programmes take focus beside their channel, moving right past a row's last
//  programme steps the grid later and left before its first steps it back, Back returns to now before it opens the
//  menu, and Select on a programme opens its details, where it can be recorded. `-ConsolationTestGuide YES` (Debug
//  builds) gives the pane stand-in channels and a stand-in guide, so no tuner or server is asked. The tests never
//  press Select on a channel or on Watch.
//

import XCTest

@MainActor
final class TVGuideTests: TVRemoteTestCase {
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// The focused element's label.
    private var focusedLabel: String {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.label
    }

    /// Opens Live TV with the stand-in guide and puts focus on channel 9.1.
    private func openGuide() {
        launch(["-ConsolationPane", "liveTV", "-ConsolationTestGuide", "YES"])
        XCTAssertTrue(element("guide.channel.9.1").waitForExistence(timeout: 10), "the grid shows its channels")
        for _ in 0..<5 where focusedID != "guide.channel.9.1" {
            press(focusedID.hasPrefix("guide.") ? .up : .down)
        }
        assertFocus("guide.channel.9.1", "focus is on the first channel (focused: \(focusedLabels))")
    }

    func testMovingPastARowsLastProgramStepsLaterAndBackReturnsToNow() {
        openGuide()
        press(.right)
        assertFocus("guide.cell.9.1.0", "right of the channel is what is on now")
        XCTAssertTrue(focusedLabel.contains("Hour 1"), "the first programme (\(focusedLabel))")
        XCTAssertTrue(focusedLabel.contains("on now"), "it is on now (\(focusedLabel))")
        press(.right)
        XCTAssertTrue(focusedLabel.contains("Hour 2"), "the next programme (\(focusedLabel))")
        XCTAssertFalse(element("guide.cell.9.1.2").exists, "two hours fit: Hour 3 isn't in view yet")

        // Right on the row's last programme: the grid steps later, and focus stays on that programme.
        press(.right)
        XCTAssertTrue(focusedLabel.contains("Hour 2"), "focus stays on Hour 2 (\(focusedLabel))")
        press(.right)
        XCTAssertTrue(focusedLabel.contains("Hour 3"), "Hour 3 came into view (\(focusedLabel))")

        // Left before the row's first programme: the grid steps back, not into the channels.
        press(.left)
        XCTAssertTrue(focusedLabel.contains("Hour 2"), "back on Hour 2 (\(focusedLabel))")
        press(.left)
        XCTAssertTrue(focusedID.hasPrefix("guide.cell.9.1."), "focus stays in the programmes (\(focusedLabels))")
        press(.right, times: 3)
        XCTAssertFalse(focusedLabel.contains("Hour 1"), "the grid is ahead of now (\(focusedLabel))")

        // Back returns to now; only the next Back opens the menu.
        press(.menu)
        XCTAssertFalse(focusedIsInPill, "Back returned to now, not to the menu (focused: \(focusedLabels))")
        XCTAssertTrue(focusedLabel.contains("Hour 1"), "focus is on what is on now (\(focusedLabel))")
        press(.left)
        assertFocus("guide.channel.9.1", "at now, left reaches the channel")
        press(.menu)
        XCTAssertTrue(waitForPillFocus(), "Back opens the menu (focused: \(focusedLabels))")
    }

    func testMovingDownKeepsTheTimeAndAChannelWithoutAGuideHasNoPrograms() {
        openGuide()
        press(.right)
        press(.down)
        XCTAssertTrue(focusedID.hasPrefix("guide.cell.9.2."), "down is the next channel's programme")
        XCTAssertTrue(focusedLabel.contains("Half 1"), "the one on now (\(focusedLabel))")
        // 20.1 has no guide: nothing to focus in its row but its channel.
        press(.down)
        XCTAssertFalse(focusedID.hasPrefix("guide.cell.20.1."), "no programme takes focus (\(focusedLabels))")
    }

    func testSelectOnAProgramOpensItsDetailsWhereItRecords() {
        openGuide()
        press(.right, times: 2)
        XCTAssertTrue(focusedLabel.contains("Hour 2"), "on the next programme (\(focusedLabel))")
        press(.select)
        XCTAssertTrue(element("guide.sheet.record").waitForExistence(timeout: 5), "its details offer Record")
        XCTAssertFalse(element("guide.sheet.watch").exists, "a later programme can't be watched yet")
        XCTAssertTrue(choose("Record"), "Record takes focus (focused: \(focusedLabels))")
        XCTAssertTrue(element("guide.sheet.cancelRecording").waitForExistence(timeout: 5),
                      "once set to record, it offers to cancel")
        XCTAssertTrue(element("guide.sheet.recording").exists, "and says it is set to record")

        // Back closes the details; the grid marks the programme.
        press(.menu)
        XCTAssertTrue(element("guide.sheet.record").waitForNonExistence(timeout: 5), "Back closes the details")
        XCTAssertFalse(focusedIsInPill, "focus is back in the grid (focused: \(focusedLabels))")
        XCTAssertTrue(focusedLabel.contains("set to record"), "the programme is marked (\(focusedLabel))")
    }
}
