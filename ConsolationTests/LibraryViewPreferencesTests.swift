//
//  LibraryViewPreferencesTests.swift
//  ConsolationTests
//

import Foundation
import MediaSourceKit
import Testing
@testable import Consolation

@MainActor
@Suite("Library view preferences")
struct LibraryViewPreferencesTests {
    private let den = SourceID(raw: "bullpen:den")
    private let attic = SourceID(raw: "bullpen:attic")
    private let garage = SourceID(raw: "plex:garage")

    /// A fresh, empty defaults domain per test.
    private func defaults() -> UserDefaults {
        let name = "LibraryViewPreferencesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func librariesStartInMenuView() {
        let preferences = LibraryViewPreferences(defaults: defaults())
        #expect(preferences.style(for: den) == .menu)
    }

    @Test func eachLibraryKeepsItsOwnStyleAcrossLaunches() {
        let store = defaults()
        let preferences = LibraryViewPreferences(defaults: store)
        preferences.adopt([den, attic])
        preferences.set(.grid, for: den)
        #expect(preferences.style(for: den) == .grid)
        #expect(preferences.style(for: attic) == .menu)

        let relaunched = LibraryViewPreferences(defaults: store)
        #expect(relaunched.style(for: den) == .grid)
        #expect(relaunched.style(for: attic) == .menu)
        #expect(relaunched.lastChosen == .grid)
    }

    @Test func aNewLibraryTakesTheStyleChosenLastAndKeepsIt() {
        let preferences = LibraryViewPreferences(defaults: defaults())
        preferences.adopt([den])
        preferences.set(.grid, for: den)
        preferences.adopt([den, garage])
        #expect(preferences.style(for: garage) == .grid)
        // A later choice in another library leaves it as it was.
        preferences.set(.menu, for: den)
        #expect(preferences.style(for: garage) == .grid)
        #expect(preferences.lastChosen == .menu)
        preferences.adopt([den, garage, attic])
        #expect(preferences.style(for: attic) == .menu)
    }

    @Test func theSwitchNamesTheOtherStyle() {
        #expect(LibraryViewStyle.menu.other == .grid)
        #expect(LibraryViewStyle.grid.other == .menu)
        #expect(String(localized: LibraryViewStyle.menu.switchTitle) == "Switch to Grid View")
        #expect(String(localized: LibraryViewStyle.grid.switchTitle) == "Switch to Menu View")
    }
}
