//
//  TVMenuReadyPaneTests.swift
//  ConsolationTests
//
//  Apple TV's menu stayed open over Live TV when Live TV was chosen before its channels loaded (shortly after
//  launch). It now closes into the pane once the pane has something to focus.
//

import Testing
@testable import Consolation

@MainActor
@Suite("Apple TV menu closing for a ready pane")
struct TVMenuReadyPaneTests {
    @Test func theMenuClosesOnceTheAwaitedPaneCanTakeFocus() {
        #expect(ShellModel.closesMenuForReadyPane(awaitsPane: true, isMenuOpen: true, focused: .liveTV,
                                                  selection: .liveTV, paneTakesFocus: true))
    }

    @Test func itStaysOpenUntilThePaneHasSomethingToFocus() {
        #expect(!ShellModel.closesMenuForReadyPane(awaitsPane: true, isMenuOpen: true, focused: .liveTV,
                                                   selection: .liveTV, paneTakesFocus: false))
    }

    @Test func aMenuTheUserOpenedOrMovedInStaysOpen() {
        // Back opened it: nothing is awaited.
        #expect(!ShellModel.closesMenuForReadyPane(awaitsPane: false, isMenuOpen: true, focused: .liveTV,
                                                   selection: .liveTV, paneTakesFocus: true))
        // The user moved to another item meanwhile.
        #expect(!ShellModel.closesMenuForReadyPane(awaitsPane: true, isMenuOpen: true, focused: .settings,
                                                   selection: .liveTV, paneTakesFocus: true))
        // Already closed.
        #expect(!ShellModel.closesMenuForReadyPane(awaitsPane: true, isMenuOpen: false, focused: nil,
                                                   selection: .liveTV, paneTakesFocus: true))
    }
}
