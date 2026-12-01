//
//  TVLogoWatchTests.swift
//  ConsolationUITests
//
//  Logo Watch's picker and its box on Apple TV. `-ConsolationTestLogoWatch YES` (Debug builds) makes "Auto-detect
//  Logos for Muting" offer three made-up logos at once and "Mark a Logo by Hand" one, over the missing-file stream
//  TVPlayerTests uses: no server, no tuner, no network, and no picture is read.
//

import XCTest

@MainActor
final class TVLogoWatchTests: TVRemoteTestCase {
    private var picker: XCUIElement { app.descendants(matching: .any)["logoWatch.picker"] }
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

    private func logo(_ number: Int) -> XCUIElement { app.buttons["logoWatch.logo.\(number)"] }

    private var framer: XCUIElement { app.descendants(matching: .any)["logoWatch.framer"] }

    /// "move 0.760 0.700 0.180 0.200": what the arrows do, then the box's left, top, width and height.
    private var box: (mode: String, numbers: [Double]) {
        let parts = (framer.value as? String ?? "").split(separator: " ")
        return (parts.first.map(String.init) ?? "", parts.dropFirst().compactMap { Double($0) })
    }

    private func launchInThePlayer() {
        launch(["-ConsolationPane", "home", "-ConsolationPlayURL", "file:///ui-test/missing.mp4",
                "-ConsolationTestLogoWatch", "YES"], waitsForPill: false)
        XCTAssertTrue(app.buttons["player.video"].waitForExistence(timeout: 5), "the player opens")
        Thread.sleep(forTimeInterval: Self.autoHide)
    }

    /// From the video: the controls, then More (the last control), Logo Watch in its menu and `title` in that one.
    private func chooseInMore(_ title: String) {
        press(.select)
        XCTAssertTrue(waitForControlsFocus(), "Select brings up the controls (\(focusedLabels))")
        // More is the last control: right stops there.
        press(.right, times: 8)
        XCTAssertTrue(chooseInLogoWatch(title), "More › Logo Watch offers \(title) (\(focusedLabels))")
    }

    /// The controls are up and focus has left the video for them: on Play/Pause at first, later on the control that
    /// had focus last (More, whose focus shows no identifier).
    private func waitForControlsFocus(timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !app.buttons["player.playPause"].exists || focusedID == "player.video" {
            guard Date() < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return true
    }

    /// With focus on More: opens it, then its Logo Watch section, and chooses `title` there.
    private func chooseInLogoWatch(_ title: String) -> Bool {
        press(.select)
        guard choose("Logo Watch") else { return false }
        Self.settle()
        return choose(title)
    }

    /// Opens the player, then More › Auto-detect Logos for Muting.
    private func openPicker() {
        launchInThePlayer()
        chooseInMore("Auto-detect Logos for Muting")
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "the picker opens")
        Self.settle()
    }

    func testLeftAndRightMoveAlongTheLogosAndSelectChecksThem() {
        openPicker()
        XCTAssertTrue(waitForFocusID("logoWatch.logo.1"), "focus starts on the first logo (\(focusedLabels))")
        XCTAssertEqual(logo(1).value as? String, "Checked", "the best logo starts checked")
        press(.right)
        XCTAssertTrue(waitForFocusID("logoWatch.logo.2"), "right moves to the next logo (\(focusedLabels))")
        XCTAssertEqual(logo(2).value as? String, "Not checked")
        press(.select)
        XCTAssertEqual(logo(2).value as? String, "Checked", "Select checks it")
        press(.select)
        XCTAssertEqual(logo(2).value as? String, "Not checked", "and unchecks it")
        press(.left)
        XCTAssertTrue(waitForFocusID("logoWatch.logo.1"), "left moves back (\(focusedLabels))")
        XCTAssertTrue(picker.exists, "the picker stays up")
        assertStillInTheApp("the picker doesn't leave the app")
    }

    func testMuteWhileGoneSavesTheWatchAndMoreCanTurnItOff() {
        openPicker()
        XCTAssertTrue(waitForFocusID("logoWatch.logo.1"), "focus starts on the first logo (\(focusedLabels))")
        press(.down)
        XCTAssertTrue(waitForFocusID("logoWatch.muteWhileAbsent"), "down reaches Mute While Gone (\(focusedLabels))")
        press(.down)
        XCTAssertTrue(waitForFocusID("logoWatch.muteWhilePresent"), "then Mute While Shown (\(focusedLabels))")
        press(.up)
        XCTAssertTrue(waitForFocusID("logoWatch.muteWhileAbsent"), "and back (\(focusedLabels))")
        press(.select)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3), "choosing closes the picker")
        XCTAssertTrue(waitForFocusID("player.video", timeout: 5), "focus returns to the video (\(focusedLabels))")

        // The watch is saved: More now offers to turn it off, without detecting again. The controls come back with
        // focus on More, the control that had it last.
        press(.select)
        XCTAssertTrue(waitForControlsFocus(), "the controls come back (\(focusedLabels))")
        XCTAssertTrue(chooseInLogoWatch("Turn Off Logo Watch"),
                      "focus is on More again, which offers Turn Off Logo Watch (\(focusedLabels))")
        assertStillInTheApp("the menu doesn't leave the app")

        // Removing it forgets the logos: More no longer offers to edit them.
        // Choosing in the menu leaves focus in the controls, on More.
        Self.settle()
        XCTAssertTrue(chooseInLogoWatch("Remove Logo Watch"), "it offers Remove Logo Watch (\(focusedLabels))")
        Self.settle()
        XCTAssertFalse(chooseInLogoWatch("Edit Logo Watch"), "nothing is left to edit (\(focusedLabels))")
        assertStillInTheApp("removing doesn't leave the app")
    }

    func testBackClosesThePickerAndSavesNothing() {
        openPicker()
        press(.menu)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3), "Back closes the picker")
        XCTAssertTrue(waitForFocusID("player.video", timeout: 5), "focus returns to the video (\(focusedLabels))")
        assertStillInTheApp("Back in the picker doesn't leave the app")
    }

    func testASavedWatchIsEditedWithoutDetectingAgain() {
        openPicker()
        XCTAssertTrue(waitForFocusID("logoWatch.logo.1"), "focus starts on the first logo (\(focusedLabels))")
        press(.down)
        XCTAssertTrue(waitForFocusID("logoWatch.muteWhileAbsent"), "down reaches Mute While Gone (\(focusedLabels))")
        press(.select)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3), "choosing closes the picker")
        XCTAssertTrue(waitForFocusID("player.video", timeout: 5), "focus returns to the video (\(focusedLabels))")

        chooseInMore("Edit Logo Watch")
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "Edit Logo Watch opens the picker")
        Self.settle()
        XCTAssertEqual(logo(1).value as? String, "Checked", "the logo chosen before is checked")
        XCTAssertEqual(logo(2).value as? String, "Not checked", "the others are kept, unchecked")
        XCTAssertEqual(app.buttons["logoWatch.muteWhileAbsent"].value as? String, "Current")

        // Check the second logo too and turn the muting around.
        XCTAssertTrue(waitForFocusID("logoWatch.logo.1"), "focus starts on the first logo (\(focusedLabels))")
        press(.right)
        press(.select)
        XCTAssertEqual(logo(2).value as? String, "Checked")
        press(.down, times: 2)
        XCTAssertTrue(waitForFocusID("logoWatch.muteWhilePresent"), "Mute While Shown (\(focusedLabels))")
        press(.select)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3), "choosing closes the picker")
        XCTAssertTrue(waitForFocusID("player.video", timeout: 5), "focus returns to the video (\(focusedLabels))")

        chooseInMore("Edit Logo Watch")
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "the picker opens again")
        Self.settle()
        XCTAssertEqual(logo(2).value as? String, "Checked", "the change was saved")
        XCTAssertEqual(logo(3).value as? String, "Not checked")
        XCTAssertEqual(app.buttons["logoWatch.muteWhilePresent"].value as? String, "Current")
        assertStillInTheApp("editing doesn't leave the app")
    }

    func testTheBoxMovesAndSizesWithTheArrowsAndPlayPauseUsesIt() {
        launchInThePlayer()
        chooseInMore("Mark a Logo by Hand")
        XCTAssertTrue(framer.waitForExistence(timeout: 5), "the box shows")
        Self.settle()
        let start = box
        XCTAssertEqual(start.mode, "move")
        XCTAssertEqual(start.numbers.count, 4, "\(String(describing: framer.value))")

        press(.left)
        press(.up)
        let moved = box
        XCTAssertLessThan(moved.numbers[0], start.numbers[0], "left moves the box left")
        XCTAssertLessThan(moved.numbers[1], start.numbers[1], "up moves it up")
        XCTAssertEqual(moved.numbers[2], start.numbers[2], accuracy: 0.000_5, "moving keeps its size")

        // Held, an arrow goes much further than a press.
        remote.press(.left, forDuration: 1.5)
        Self.settle()
        let held = box
        XCTAssertLessThan(held.numbers[0], moved.numbers[0] - 0.05, "holding left moves it faster")

        press(.select)
        XCTAssertEqual(box.mode, "size", "Select switches the arrows to its size")
        press(.right)
        press(.down)
        let sized = box
        XCTAssertGreaterThan(sized.numbers[2], held.numbers[2], "right widens it")
        XCTAssertGreaterThan(sized.numbers[3], held.numbers[3], "down makes it taller")
        press(.select)
        XCTAssertEqual(box.mode, "move", "Select switches back")

        press(.playPause)
        XCTAssertTrue(picker.waitForExistence(timeout: 8), "Play/Pause uses the box: the picker opens")
        XCTAssertFalse(framer.exists, "the box is gone")
        Self.settle()
        XCTAssertTrue(waitForFocusID("logoWatch.logo.1"), "focus is on the logo it learned (\(focusedLabels))")
        XCTAssertEqual(logo(1).value as? String, "Checked")
        assertStillInTheApp("the box doesn't leave the app")
    }

    /// The box is steered by its middle, so its cross hairs reach a logo at the picture's edge: the box hangs over.
    func testTheBoxHangsOverTheEdgeSoItsMiddleReachesIt() {
        launchInThePlayer()
        chooseInMore("Mark a Logo by Hand")
        XCTAssertTrue(framer.waitForExistence(timeout: 5), "the box shows")
        Self.settle()
        let start = box
        XCTAssertEqual(start.numbers.count, 4, "\(String(describing: framer.value))")
        remote.press(.right, forDuration: 3)
        Self.settle()
        let moved = box
        XCTAssertEqual(moved.numbers[0] + moved.numbers[2] / 2, 1, accuracy: 0.002, "its middle is at the edge")
        XCTAssertGreaterThan(moved.numbers[0] + moved.numbers[2], 1.05, "the box hangs over it")
        XCTAssertEqual(moved.numbers[2], start.numbers[2], accuracy: 0.000_5, "at the size it had")

        press(.select)
        press(.left)
        let sized = box
        XCTAssertLessThan(sized.numbers[2], moved.numbers[2], "left narrows it")
        XCTAssertEqual(sized.numbers[0] + sized.numbers[2] / 2, 1, accuracy: 0.002, "about the same middle")
        assertStillInTheApp("the box doesn't leave the app")
    }

    func testBackClosesTheBoxAndSavesNothing() {
        launchInThePlayer()
        chooseInMore("Mark a Logo by Hand")
        XCTAssertTrue(framer.waitForExistence(timeout: 5), "the box shows")
        Self.settle()
        press(.menu)
        XCTAssertTrue(framer.waitForNonExistence(timeout: 3), "Back closes the box")
        XCTAssertTrue(waitForFocusID("player.video", timeout: 5), "focus returns to the video (\(focusedLabels))")
        assertStillInTheApp("Back in the box doesn't leave the app")
    }
}
