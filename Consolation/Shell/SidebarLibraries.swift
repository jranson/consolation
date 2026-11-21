//
//  SidebarLibraries.swift
//  Consolation
//
//  Libraries shown on their own in the sidebar (Settings › Library Servers › Show in Sidebar, off by default). Each
//  shown library is a pill item (`ShellItem.libraryServer`) that opens straight into it, listed after Library in the
//  order of Settings. Its icon is the app's symbol for its kind of server, or one letter or digit the user picks.
//

import Foundation
import MediaSourceKit

/// A library server the sidebar can show: its identity, its name, and the user's sidebar choices for it.
nonisolated struct SidebarLibrary: Equatable, Sendable {
    let id: SourceID
    let name: String
    var options = SidebarLibraryOptions()

    /// The pill's icon: the user's letter or digit in a square, or the symbol for the kind of server.
    var systemImage: String {
        if let mark = options.validMark { return "\(mark.lowercased()).square" }
        return Self.kindSymbol(for: id)
    }

    /// The app's symbol for a kind of library server, as Settings › Library Servers shows it.
    static func kindSymbol(for id: SourceID) -> String {
        id.raw.hasPrefix("plex:") ? "play.square.stack" : "server.rack"
    }
}

/// One library's sidebar choices.
nonisolated struct SidebarLibraryOptions: Codable, Equatable, Sendable {
    /// Shown as its own sidebar item.
    var isShown = false
    /// One letter (A–Z) or digit (0–9) for its icon; nil for the kind's symbol.
    var mark: String?

    /// The letters and digits an icon can show.
    static let marks: [String] = (UnicodeScalar("A").value...UnicodeScalar("Z").value)
        .compactMap { UnicodeScalar($0).map(String.init) } + (0...9).map(String.init)

    /// `mark` when it is one of `marks`.
    var validMark: String? {
        mark.flatMap { Self.marks.contains($0) ? $0 : nil }
    }
}
