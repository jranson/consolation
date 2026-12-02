//
//  TVRemoteMenuTests.swift
//  ConsolationUITests
//
//  Apple TV's long-press menu over the video: a long press of Select opens it with focus on its first row and
//  without also counting as Select (the controls stay away), its rows are the ones that apply, Back closes it, and a
//  chosen row acts and closes it. In multi-view it opens for the focused tile, with Edit and Exit Multi-view. The
//  streams are local files that don't exist, as in TVPlayerTests: nothing touches the network or a tuner. The menu
//  is the system's, whose items show to XCTest only through focus.
//

import XCTest

@MainActor
final class TVRemoteMenuTests: TVRemoteTestCase {
    /// The controls hide 3 s after the last input.
    private static let autoHide: TimeInterval = 4
    private func launchInThePlayer(_ extraArguments: [String] = []) {
        launch(["-ConsolationPane", "home", "-ConsolationPlayURL", "file:///ui-test/missing.mp4"] + extraArguments,
               waitsForPill: false)
        XCTAssertTrue(app.buttons["player.video"].waitForExistence(timeout: 5), "the player opens")
        Thread.sleep(forTimeInterval: Self.autoHide)
        XCTAssertFalse(app.buttons["player.playPause"].exists, "the controls have hidden")
    }

    /// Long-presses Select and waits for the menu, with focus on `first`.
    private func openMenu(expecting first: String, line: UInt = #line) {
        remote.press(.select, forDuration: 1.5)
        Self.settle()
        XCTAssertTrue(waitForFocus(on: first),
                      "a long press of Select opens the menu on \(first) (focused: \(focusedLabels))", line: line)
    }

    /// The menu's rows from the focused one down, leaving focus on the last. The last row reads Show Stats or Hide
    /// Stats, as the simulator's saved setting has it: `Self.stats` stands for either.
    private func rowsFromFocus() -> [String] {
        allRowsFromFocus().map { $0 == "Show Stats" || $0 == "Hide Stats" ? Self.stats : $0 }
    }

    private static let stats = "Show or Hide Stats"

    private func allRowsFromFocus() -> [String] {
        var rows: [String] = []
        for _ in 0..<12 {
            guard let label = focusedRow, label != rows.last else { break }
            rows.append(label)
            press(.down)
        }
        return rows
    }

    /// The focused menu row's title.
    private var focusedRow: String? {
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        guard focused.exists else { return nil }
        if !focused.label.isEmpty { return focused.label }
        // A menu cell: the label is on something inside it.
        let labeled = focused.descendants(matching: .any).matching(NSPredicate(format: "label != ''")).firstMatch
        return labeled.exists ? labeled.label : nil
    }

    private func waitForFocusID(_ identifier: String, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while focusedID != identifier {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return true
    }

    func testALongPressOpensTheMenuAndIsNotASelect() {
        launchInThePlayer()
        openMenu(expecting: "Mute")
        XCTAssertFalse(app.buttons["player.playPause"].exists, "the long press didn't also show the controls")
        // A plain stream: only the rows that always show, and focus stays in the menu at its end.
        XCTAssertEqual(rowsFromFocus(), ["Mute", "Stop Playback", Self.stats])

        press(.menu)
        XCTAssertTrue(waitForFocusID("player.video"), "Back closes the menu: the video has focus (\(focusedLabels))")
        XCTAssertFalse(app.buttons["player.playPause"].exists, "the controls are still away")
        assertStillInTheApp("Back in the menu doesn't leave the app")

        press(.select)
        XCTAssertTrue(waitForFocusID("player.playPause"), "Select still shows the controls (\(focusedLabels))")
    }

    func testChoosingARowActsAndClosesTheMenu() {
        launchInThePlayer()
        openMenu(expecting: "Mute")
        press(.select)
        XCTAssertTrue(waitForFocusID("player.video"), "choosing Mute closes the menu (focused: \(focusedLabels))")
        XCTAssertFalse(app.buttons["player.playPause"].exists, "choosing a row doesn't show the controls")

        // Show Stats or Hide Stats, as the simulator has it saved: choosing the row turns it around, and choosing it
        // again puts the setting back.
        openMenu(expecting: "Unmute")
        let before = allRowsFromFocus()
        let other = before.last == "Show Stats" ? "Hide Stats" : "Show Stats"
        XCTAssertEqual(before.dropLast(), ["Unmute", "Stop Playback"], "the rows say what they now do")
        press(.select)
        XCTAssertTrue(waitForFocusID("player.video"), "choosing it closes the menu (focused: \(focusedLabels))")

        openMenu(expecting: "Unmute")
        XCTAssertEqual(allRowsFromFocus().last, other, "the stats row turned around")
        press(.select)
        XCTAssertTrue(waitForFocusID("player.video"), "choosing it closes the menu (focused: \(focusedLabels))")

        openMenu(expecting: "Unmute")
        XCTAssertTrue(choose("Stop Playback"), "Stop Playback is in the menu (focused: \(focusedLabels))")
        // Nothing plays: the app leaves the player, and the menu takes focus.
        XCTAssertTrue(app.buttons["player.video"].waitForNonExistence(timeout: 3), "playback stopped")
        XCTAssertTrue(waitForPillFocus(), "focus is in the menu (focused: \(focusedLabels))")
        assertStillInTheApp("stopping doesn't leave the app")
    }

    func testRecordOpensItsChoices() {
        launchInThePlayer(["-ConsolationTestRecording", "YES"])
        openMenu(expecting: "Mute")
        XCTAssertEqual(rowsFromFocus(), ["Mute", "Stop Playback", "Record", Self.stats],
                       "what plays can be recorded: Record shows")
        press(.up)
        XCTAssertTrue(focusedShows("Record"), "Record follows Stop Playback (focused: \(focusedLabels))")
        press(.select)
        XCTAssertTrue(waitForFocus(on: "Record from the Start"), "Record opens its choices (\(focusedLabels))")
        press(.menu)
        XCTAssertTrue(waitForFocusID("player.video"), "Back closes them: the video has focus (\(focusedLabels))")

        openMenu(expecting: "Mute")
        XCTAssertTrue(choose("Record"), "Record again (focused: \(focusedLabels))")
        XCTAssertTrue(waitForFocus(on: "Record from the Start"), "its choices again (\(focusedLabels))")
        press(.select)
        XCTAssertTrue(waitForFocusID("player.video"), "choosing closes them (focused: \(focusedLabels))")

        openMenu(expecting: "Mute")
        XCTAssertTrue(choose("Recording"), "the row reads Recording once it records (focused: \(focusedLabels))")
        // The chooser opens on a choice that isn't destructive; Stop Recording is beside it.
        XCTAssertTrue(waitForFocus(on: "Record 30 More Minutes"), "its choices open (\(focusedLabels))")
        press(.up)
        if !focusedShows("Stop Recording") { press(.down, times: 2) }
        XCTAssertTrue(focusedShows("Stop Recording"), "it offers Stop Recording (\(focusedLabels))")
        press(.select)
        XCTAssertTrue(waitForFocusID("player.video"), "stopping closes them (focused: \(focusedLabels))")
        openMenu(expecting: "Mute")
        XCTAssertEqual(rowsFromFocus(), ["Mute", "Stop Playback", "Record", Self.stats], "Record again")
    }

    // MARK: - Multi-view

    private var tiles: XCUIElementQuery { app.buttons.matching(identifier: "multiview.tile") }

    private var focusedTile: XCUIElement { tiles.matching(NSPredicate(format: "hasFocus == true")).firstMatch }

    private func launchWithThreeTiles() {
        launch(["-ConsolationPane", "home", "-ConsolationPlayURL", "file:///ui-test/one.ts",
                "-ConsolationAddTileURLs", "file:///ui-test/two.ts,file:///ui-test/three.ts"],
               waitsForPill: false)
        XCTAssertTrue(tiles.element(boundBy: 2).waitForExistence(timeout: 8), "three tiles play")
        Self.settle()
    }

    func testMultiViewsLongPressOffersEditAndExit() {
        launchWithThreeTiles()
        XCTAssertTrue(focusedTile.waitForExistence(timeout: 3), "a tile has focus (focused: \(focusedLabels))")
        let cell = focusedTile.frame
        let arrangement = app.descendants(matching: .any)["multiview.arrangement"]

        openMenu(expecting: "Edit Multi-view")
        XCTAssertEqual(rowsFromFocus(), ["Edit Multi-view", "Exit Multi-view", "Mute", "Stop Playback", Self.stats])
        XCTAssertFalse(arrangement.exists, "the arrangement panel waits for Edit Multi-view")
        press(.menu)
        XCTAssertTrue(focusedTile.waitForExistence(timeout: 3), "Back returns to a tile (\(focusedLabels))")
        XCTAssertEqual(focusedTile.frame.width, cell.width, accuracy: 2,
                       "the long press didn't bring the tile forward")

        openMenu(expecting: "Edit Multi-view")
        press(.select)
        XCTAssertTrue(arrangement.waitForExistence(timeout: 3), "Edit Multi-view opens the arrangement panel")
        press(.menu)
        XCTAssertTrue(arrangement.waitForNonExistence(timeout: 3), "Back closes the panel")
        XCTAssertTrue(focusedTile.waitForExistence(timeout: 3), "focus returns to a tile (\(focusedLabels))")

        openMenu(expecting: "Edit Multi-view")
        XCTAssertTrue(choose("Exit Multi-view"), "Exit Multi-view is in the menu (focused: \(focusedLabels))")
        XCTAssertTrue(tiles.element(boundBy: 1).waitForNonExistence(timeout: 5), "one stream is left")
        XCTAssertTrue(waitForFocusID("player.video", timeout: 5), "the one video has focus (\(focusedLabels))")
    }

    /// A tile whose video isn't live offers Pause When Not in Focus, which then reads Keep Playing When Not in Focus;
    /// the arrangement panel shows the same choice.
    func testATileThatIsNotLiveOffersPauseWhenNotInFocus() {
        launch(["-ConsolationPane", "home", "-ConsolationPlayURL", "file:///ui-test/one.ts",
                "-ConsolationAddTileURLs", "file:///ui-test/movie.mp4"], waitsForPill: false)
        XCTAssertTrue(tiles.element(boundBy: 1).waitForExistence(timeout: 8), "two tiles play")
        Self.settle()
        XCTAssertTrue(focusedTile.waitForExistence(timeout: 3), "a tile has focus (focused: \(focusedLabels))")

        openMenu(expecting: "Edit Multi-view")
        XCTAssertEqual(rowsFromFocus(), ["Edit Multi-view", "Pause When Not in Focus", "Exit Multi-view", "Mute",
                                         "Stop Playback", Self.stats])
        press(.menu)
        XCTAssertTrue(focusedTile.waitForExistence(timeout: 3), "Back returns to the tile (\(focusedLabels))")
        openMenu(expecting: "Edit Multi-view")
        XCTAssertTrue(choose("Pause When Not in Focus"), "it can be chosen (\(focusedLabels))")
        XCTAssertTrue(focusedTile.waitForExistence(timeout: 3), "choosing it closes the menu (\(focusedLabels))")

        openMenu(expecting: "Edit Multi-view")
        press(.down)
        XCTAssertTrue(focusedShows("Keep Playing When Not in Focus"), "the row turned around (\(focusedLabels))")
        press(.up)
        press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["multiview.autoPause"].waitForExistence(timeout: 3),
                      "the arrangement panel has it too")
        press(.menu)
        XCTAssertTrue(focusedTile.waitForExistence(timeout: 3), "Back closes the panel (\(focusedLabels))")
    }
}
