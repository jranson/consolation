//
//  TVLiveTVMenuTests.swift
//  ConsolationUITests
//
//  Live TV chosen in Apple TV's menu before its channels have loaded (shortly after launch, from a slow tuner): the
//  pane has nothing to focus yet, so the menu stays open, and it used to stay open after the channels arrived, over
//  the Live TV pane. It now closes into the pane once they do. `-ConsolationTestLineupDelay` (Debug builds) holds the
//  lineup back. The test reads this simulator's own tuner's lineup and never presses Select on a channel.
//

import XCTest

@MainActor
final class TVLiveTVMenuTests: TVRemoteTestCase {
    func testLiveTVChosenBeforeItsChannelsLoadClosesTheMenuOnceTheyDo() throws {
        launch(["-ConsolationPane", "home", "-ConsolationTestLineupDelay", "5"])
        press(.menu)
        XCTAssertTrue(waitForPillFocus(), "Back opens the menu (focused: \(focusedLabels))")
        guard app.buttons["pill.liveTV"].exists else { throw XCTSkip("no tuner on this simulator") }
        for _ in 0..<4 where focusedID != "pill.liveTV" {
            press(.down)
        }
        assertFocus("pill.liveTV", "on Live TV")
        press(.select)
        // Nothing to focus yet: the menu stays open on Live TV, over the pane.
        XCTAssertTrue(focusedIsInPill, "the menu waits for the channels (focused: \(focusedLabels))")
        XCTAssertTrue(app.buttons["pill.liveTV"].isSelected, "Live TV is the pane behind the menu")

        // Once the channels arrive, the menu closes into the pane.
        XCTAssertTrue(app.buttons["pill.liveTV"].waitForNonExistence(timeout: 15),
                      "the menu closes once the channels load (focused: \(focusedLabels))")
        XCTAssertTrue(menuHeader.label.contains("Live TV"), "the header shows Live TV (\(menuHeader.label))")
        XCTAssertFalse(focusedIsInPill, "focus is in the Live TV pane (focused: \(focusedLabels))")
    }

    /// Moving to another item while the channels load is a choice of its own: the menu stays open there.
    func testMovingInTheMenuMeanwhileKeepsItOpen() throws {
        launch(["-ConsolationPane", "home", "-ConsolationTestLineupDelay", "5"])
        press(.menu)
        XCTAssertTrue(waitForPillFocus(), "Back opens the menu (focused: \(focusedLabels))")
        guard app.buttons["pill.liveTV"].exists else { throw XCTSkip("no tuner on this simulator") }
        for _ in 0..<4 where focusedID != "pill.liveTV" {
            press(.down)
        }
        press(.select)
        XCTAssertTrue(focusedIsInPill, "the menu waits for the channels (focused: \(focusedLabels))")
        press(.down)
        let moved = focusedID
        // Past the lineup delay, the menu is still open where the user went.
        Thread.sleep(forTimeInterval: 7)
        XCTAssertTrue(focusedIsInPill, "the menu stays open (focused: \(focusedLabels))")
        assertFocus(moved, "focus stays where the user moved it")
    }
}
