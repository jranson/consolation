//
//  TVLibraryTests.swift
//  ConsolationUITests
//
//  The Library pane on Apple TV, with this simulator's own library server. Select here only opens folders (a server,
//  Recording Now), never plays anything.
//

import XCTest

@MainActor
final class TVLibraryTests: TVRemoteTestCase {
    /// Whether the focused element's label contains `text`.
    private func focusedContains(_ text: String) -> Bool {
        focusedLabels.contains { $0.contains(text) }
    }

    /// An empty folder (Recording Now with nothing recording) had nothing to focus, so Back left the app, and coming
    /// back landed in the same folder with no way out. The empty folder now holds focus and Back closes it.
    func testBackClosesAnEmptyFolder() throws {
        launch(["-ConsolationPane", "library"])
        guard menuHeader.label.contains("Librar") else {
            throw XCTSkip("no library server on this simulator (\(menuHeader.label))")
        }
        guard !focusedIsInPill, !focusedContains("Add Source") else {
            throw XCTSkip("focus isn't on a library server (\(focusedLabels))")
        }
        press(.select)
        var found = false
        for _ in 0..<15 {
            if focusedContains("Recording Now") {
                found = true
                break
            }
            press(.down)
        }
        guard found else { throw XCTSkip("the server has no Recording Now folder (\(focusedLabels))") }
        press(.select)
        let placeholder = app.descendants(matching: .any)["library.placeholder"]
        // The folder loads from the server; "Nothing here yet." replaces the spinner, both holding focus.
        Thread.sleep(forTimeInterval: 2)
        guard placeholder.exists else { throw XCTSkip("something is recording now (\(focusedLabels))") }
        assertFocus("library.placeholder", "the empty folder holds focus")
        press(.menu)
        assertStillInTheApp("Back closes the folder instead of leaving the app")
        XCTAssertTrue(placeholder.waitForNonExistence(timeout: 3), "the folder closed")
        XCTAssertFalse(focusedID.isEmpty && focusedLabels.isEmpty, "focus is back in the server's folder")
    }

    private var grid: XCUIElement { app.descendants(matching: .any)["library.grid"] }

    /// Long-presses Select and picks `title` in the menu that opens, moving down to it (never pressing Select on
    /// Play or Add to Multi-view, which would play), and checks Cancel follows it. Menu items show to XCTest only
    /// through focus. Returns whether `title` was there.
    private func longPressAndChoose(_ title: String) -> Bool {
        remote.press(.select, forDuration: 1.5)
        Self.settle()
        for _ in 0..<5 where !focusedShows(title) {
            press(.down)
        }
        guard focusedShows(title) else { return false }
        press(.down)
        XCTAssertTrue(focusedShows("Cancel"), "Cancel follows the view switch (focused: \(focusedLabels))")
        press(.up)
        guard focusedShows(title) else { return false }
        press(.select)
        return true
    }

    /// A long press switches the library between Menu and Grid view and keeps the folder open; the library keeps
    /// its view. The test switches back, so the simulator's library ends in the view it started in.
    func testALongPressSwitchesBetweenMenuAndGridView() throws {
        launch(["-ConsolationPane", "library"])
        guard menuHeader.label.contains("Librar") else {
            throw XCTSkip("no library server on this simulator (\(menuHeader.label))")
        }
        guard !focusedIsInPill, !focusedContains("Add Source") else {
            throw XCTSkip("focus isn't on a library server (\(focusedLabels))")
        }
        let serverHeader = menuHeader.label
        press(.select)
        Thread.sleep(forTimeInterval: 2)
        let startsInGrid = grid.exists
        let first = startsInGrid ? "Switch to Menu View" : "Switch to Grid View"
        let back = startsInGrid ? "Switch to Grid View" : "Switch to Menu View"

        XCTAssertTrue(longPressAndChoose(first), "the long press offers \(first) (focused: \(focusedLabels))")
        if startsInGrid {
            XCTAssertTrue(grid.waitForNonExistence(timeout: 5), "Menu view replaces the grid")
        } else {
            XCTAssertTrue(grid.waitForExistence(timeout: 10), "Grid view replaces the list")
        }
        assertStillInTheApp("switching views stays in the folder")
        XCTAssertEqual(menuHeader.label, serverHeader, "still in the Library pane")

        XCTAssertTrue(longPressAndChoose(back), "the long press offers \(back) (focused: \(focusedLabels))")
        if startsInGrid {
            XCTAssertTrue(grid.waitForExistence(timeout: 10), "back in Grid view")
        } else {
            XCTAssertTrue(grid.waitForNonExistence(timeout: 5), "back in Menu view")
        }
    }
}
