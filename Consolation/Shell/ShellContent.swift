//
//  ShellContent.swift
//  Consolation
//
//  What the panes have to show, which decides whether the menu lists them: Live TV needs a tuner, Library a library
//  server, Now Playing something playing, and a library's own item that library, shown in the sidebar. App-wide, like
//  the hidden items (`PillSettings`).
//

import Foundation
import MediaSourceKit

nonisolated struct ShellContent: Equatable, Sendable {
    /// Tuners added (Live TV).
    var tunerCount: Int
    /// Library servers added (Bullpen, Plex).
    var libraryCount: Int
    /// The player or YouTube's embed is playing something.
    var isPlaying: Bool
    /// The library servers, in Settings order, with their sidebar choices. `PillSettings.content` fills the choices.
    var libraries: [SidebarLibrary] = []

    /// Every pane has something: the default before the app's models are attached, and in tests.
    static let everything = ShellContent(tunerCount: 1, libraryCount: 1, isPlaying: true)

    /// The libraries shown as their own sidebar items, in order.
    var sidebarLibraries: [SidebarLibrary] { libraries.filter(\.options.isShown) }

    /// Whether `item`'s pane has anything to show, so the menu lists it.
    func hasContent(_ item: ShellItem) -> Bool {
        switch item {
        case .liveTV: tunerCount > 0
        case .library: libraryCount > 0
        case .nowPlaying: isPlaying
        case .libraryServer(let source): sidebarLibraries.contains { $0.id == source }
        case .home, .quickPlay, .captureCard, .settings: true
        }
    }

    /// The item's name in the menu: Library is "Libraries" with more than one server, and a library item is the
    /// server's name.
    @MainActor func title(for item: ShellItem) -> LocalizedStringResource {
        if let source = item.librarySource, let library = libraries.first(where: { $0.id == source }) {
            return "\(library.name)"
        }
        return item == .library && libraryCount > 1 ? "Libraries" : item.title
    }

    /// The item's icon in the menu: a library item's own.
    @MainActor func systemImage(for item: ShellItem) -> String {
        guard let source = item.librarySource, let library = libraries.first(where: { $0.id == source }) else {
            return item.systemImage
        }
        return library.systemImage
    }
}
