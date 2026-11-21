//
//  SidebarLibraryTests.swift
//  ConsolationTests
//
//  A library shown in the sidebar is its own pill item after Library, named for the server, with its kind's symbol
//  or the user's letter; it survives as a raw value, leaves the menu when its server is removed or hidden again, and
//  takes ⌘7–⌘9 in order.
//

import Foundation
import MediaSourceKit
import SwiftUI
import Testing
@testable import Consolation

@MainActor
struct SidebarLibraryTests {
    private static let den = SourceID(raw: "bullpen:den")
    private static let attic = SourceID(raw: "plex:attic")

    private static func defaults() -> UserDefaults {
        UserDefaults(suiteName: "ConsolationTests.\(UUID().uuidString)") ?? .standard
    }

    private final class Box {
        var content = ShellContent(tunerCount: 0, libraryCount: 2, isPlaying: false,
                                   libraries: [SidebarLibrary(id: den, name: "Den"),
                                               SidebarLibrary(id: attic, name: "Attic")])
    }

    private static func settings(_ box: Box, defaults: UserDefaults = defaults()) -> PillSettings {
        let settings = PillSettings(defaults: defaults)
        settings.readContent = { box.content }
        return settings
    }

    @Test func librariesAreHiddenUntilShown() {
        let box = Box()
        let settings = Self.settings(box)
        #expect(!settings.visibleItems.contains { $0.librarySource != nil })

        settings.setShown(Self.attic, true)
        settings.setShown(Self.den, true)
        // After Library, in Settings order (Bullpen, then Plex), whatever order they were shown in.
        let items = settings.visibleItems
        let library = try? #require(items.firstIndex(of: .library))
        #expect(items.dropFirst((library ?? 0) + 1).prefix(2) == [.libraryServer(Self.den), .libraryServer(Self.attic)])

        // Hiding Library keeps the libraries' own items.
        settings.setHidden(.library, true)
        #expect(settings.visibleItems.contains(.libraryServer(Self.den)))
        settings.setShown(Self.den, false)
        #expect(!settings.visibleItems.contains(.libraryServer(Self.den)))
    }

    @Test func choicesAreSavedOnThisDevice() {
        let defaults = Self.defaults()
        let box = Box()
        let settings = Self.settings(box, defaults: defaults)
        settings.setShown(Self.den, true)
        settings.setMark(Self.den, "K")
        let reloaded = Self.settings(box, defaults: defaults)
        #expect(reloaded.options(for: Self.den) == SidebarLibraryOptions(isShown: true, mark: "K"))
        #expect(reloaded.options(for: Self.attic) == SidebarLibraryOptions())
    }

    @Test func itemsAreNamedForTheirServerWithTheirIcon() {
        let box = Box()
        let settings = Self.settings(box)
        settings.setShown(Self.den, true)
        settings.setShown(Self.attic, true)
        settings.setMark(Self.attic, "7")
        let content = settings.content
        #expect(String(localized: content.title(for: .libraryServer(Self.den))) == "Den")
        #expect(content.systemImage(for: .libraryServer(Self.den)) == "server.rack")
        #expect(content.systemImage(for: .libraryServer(Self.attic)) == "7.square")
        settings.setMark(Self.attic, nil)
        #expect(settings.content.systemImage(for: .libraryServer(Self.attic)) == "play.square.stack")
        // A mark that isn't one letter or digit falls back to the kind's symbol.
        #expect(SidebarLibrary(id: Self.den, name: "Den", options: .init(isShown: true, mark: "??")).systemImage
            == "server.rack")
    }

    @Test func itemsSurviveAsRawValues() throws {
        let item = ShellItem.libraryServer(Self.den)
        #expect(item.rawValue == "library:bullpen:den")
        #expect(ShellItem(rawValue: item.rawValue) == item)
        #expect(ShellItem(rawValue: "library") == .library)
        #expect(ShellItem(rawValue: "library:") == nil)
        let data = try JSONEncoder().encode([item, .home])
        #expect(try JSONDecoder().decode([ShellItem].self, from: data) == [item, .home])
        #expect(!ShellItem.allCases.contains(item))
        #expect(!item.isHideable)
    }

    @Test func aRemovedServerLeavesTheMenu() {
        let box = Box()
        let settings = Self.settings(box)
        settings.setShown(Self.den, true)
        let shell = ShellModel(settings: settings, defaults: Self.defaults())
        shell.selection = .libraryServer(Self.den)
        #expect(ShellModel.restorable(.libraryServer(Self.den), hidden: [], content: settings.content)
            == .libraryServer(Self.den))
        box.content.libraries.removeFirst()
        shell.leaveSelectionIfNotVisible()
        #expect(shell.selection == .home)
        #expect(ShellModel.restorable(.libraryServer(Self.den), hidden: [], content: settings.content) == .home)
    }

    @Test func theFirstThreeLibrariesTakeCommandSevenToNine() {
        let box = Box()
        box.content.libraries += ["bullpen:a", "bullpen:b"].map { SidebarLibrary(id: SourceID(raw: $0), name: $0) }
        let settings = Self.settings(box)
        for library in box.content.libraries { settings.setShown(library.id, true) }
        let shell = ShellModel(settings: settings, defaults: Self.defaults())
        let keys = box.content.libraries.map { shell.shortcutKey(for: .libraryServer($0.id)) }
        #expect(keys == ["7", "8", "9", nil])
        #expect(shell.shortcutKey(for: .library) == "5")
    }
}
