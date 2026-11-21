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

    /// Grid view's long press offers the sort and the filter, each naming its choice, and opens a chooser for each.
    /// The test puts both back (Server Order, All) and the library back in the view it started in.
    func testGridViewsLongPressSortsAndFilters() throws {
        launch(["-ConsolationPane", "library"])
        guard menuHeader.label.contains("Librar") else {
            throw XCTSkip("no library server on this simulator (\(menuHeader.label))")
        }
        guard !focusedIsInPill, !focusedContains("Add Source") else {
            throw XCTSkip("focus isn't on a library server (\(focusedLabels))")
        }
        press(.select)
        Thread.sleep(forTimeInterval: 2)
        let startsInGrid = grid.exists
        if !startsInGrid {
            XCTAssertTrue(longPressAndChoose("Switch to Grid View"), "Grid view (focused: \(focusedLabels))")
            XCTAssertTrue(grid.waitForExistence(timeout: 10), "Grid view replaces the list")
        }
        defer {
            if !startsInGrid { _ = longPressAndChoose("Switch to Menu View") }
        }
        guard longPressAndChoose("Sort: Server Order", cancelFollows: false) else {
            throw XCTSkip("the library isn't in Server Order, or has no videos (\(focusedLabels))")
        }
        XCTAssertTrue(choose("Name"), "the sort chooser offers Name (focused: \(focusedLabels))")
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(grid.exists, "still in Grid view")
        XCTAssertTrue(longPressAndChoose("Sort: Name", cancelFollows: false), "the sort is now Name")
        XCTAssertTrue(choose("Server Order"), "back to Server Order (focused: \(focusedLabels))")
        Thread.sleep(forTimeInterval: 2)

        XCTAssertTrue(longPressAndChoose("Show: All", cancelFollows: false), "the filter shows All")
        XCTAssertTrue(choose("In Progress"), "the filter chooser offers In Progress (focused: \(focusedLabels))")
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(longPressAndChoose("Show: In Progress", cancelFollows: false), "the filter is In Progress")
        XCTAssertTrue(choose("All"), "back to All (focused: \(focusedLabels))")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(grid.exists, "still in Grid view")
    }
}

/// A library shown in the sidebar (`-ConsolationTestSidebarLibraries`, this launch only) is its own menu item: it
/// opens straight into the library, Back closes a folder inside it, and Back at its top level opens the menu.
@MainActor
final class TVSidebarLibraryTests: TVRemoteTestCase {
    func testALibrarysOwnItemOpensIntoItAndBackWorks() throws {
        launch(["-ConsolationPane", "home", "-ConsolationTestSidebarLibraries", "YES"])
        press(.menu)
        XCTAssertTrue(waitForPillFocus(), "Back opens the menu")
        let isLibraryItem = NSPredicate(format: "identifier BEGINSWITH 'pill.library:'")
        let item = app.descendants(matching: .any).matching(isLibraryItem).firstMatch
        guard item.exists else { throw XCTSkip("no library server on this simulator") }
        let name = item.label
        for _ in 0..<8 where focusedID != item.identifier { press(.down) }
        assertFocus(item.identifier, "the library's own item follows Library in the menu")
        press(.select)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(menuHeader.label.contains(name), "the header names the library (\(menuHeader.label))")
        XCTAssertFalse(focusedIsInPill, "focus moved into the library")
        // Select in Grid view could play: switch to Menu view for the test, and back at the end.
        let startsInGrid = app.descendants(matching: .any)["library.grid"].exists
        if startsInGrid {
            XCTAssertTrue(longPressAndChoose("Switch to Menu View"), "Menu view (focused: \(focusedLabels))")
            Thread.sleep(forTimeInterval: 2)
        }
        defer {
            if startsInGrid {
                _ = longPressAndChoose("Switch to Grid View")
            }
        }
        // The library's top level lists its folders: Select opens the focused one, Back closes it.
        let folder = focusedLabels.first ?? ""
        press(.select)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertNotEqual(focusedLabels.first ?? "", folder, "the folder opened")
        press(.menu)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(focusedIsInPill, "Back closes the folder first")
        XCTAssertTrue(focusedLabels.contains(folder), "back at the library's top level (\(focusedLabels))")
        press(.menu)
        XCTAssertTrue(waitForPillFocus(), "Back at the top level opens the menu")
        assertFocus(item.identifier, "on the library's own item")
        press(.select)
        Thread.sleep(forTimeInterval: 2)
    }
}
