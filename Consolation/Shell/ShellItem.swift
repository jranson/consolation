//
//  ShellItem.swift
//  Consolation
//

import MediaSourceKit
import SwiftUI

/// The panes the pill switches between. Raw values are persisted, so don't rename them. `allCases` is the fixed panes;
/// a library the user shows in the sidebar (Settings › Library Servers › Show in Sidebar) is its own item,
/// `.libraryServer`, listed after Library (`PillSettings.visibleItems`).
nonisolated enum ShellItem: Hashable, Sendable, CaseIterable, RawRepresentable, PillItem, Codable {
    case home
    case liveTV
    case quickPlay
    case library
    case nowPlaying
    /// Today's capture card viewer, just above Settings. Mac and iPad only (`CaptureCardSupport`).
    case captureCard
    case settings
    /// One library server, opened straight into its top level. Its name and icon come from `ShellContent`.
    case libraryServer(SourceID)

    /// The fixed panes, in pill order.
    static let allCases: [ShellItem] = [.home, .liveTV, .quickPlay, .library, .nowPlaying, .captureCard, .settings]

    /// A library item's raw value: this prefix, then its `SourceID` (`library:bullpen:…`).
    private static let libraryPrefix = "library:"

    init?(rawValue: String) {
        if rawValue.hasPrefix(Self.libraryPrefix) {
            let source = String(rawValue.dropFirst(Self.libraryPrefix.count))
            guard !source.isEmpty else { return nil }
            self = .libraryServer(SourceID(raw: source))
            return
        }
        guard let item = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = item
    }

    var rawValue: String {
        switch self {
        case .home: "home"
        case .liveTV: "liveTV"
        case .quickPlay: "quickPlay"
        case .library: "library"
        case .nowPlaying: "nowPlaying"
        case .captureCard: "captureCard"
        case .settings: "settings"
        case .libraryServer(let source): Self.libraryPrefix + source.raw
        }
    }

    init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let item = ShellItem(rawValue: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Unknown pane \(raw)"))
        }
        self = item
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    var id: String { rawValue }

    /// The library a library item opens.
    var librarySource: SourceID? {
        if case .libraryServer(let source) = self { source } else { nil }
    }

    /// A library item's name is the server's (`ShellContent.title(for:)`); "Library" stands in without one.
    var title: LocalizedStringResource {
        switch self {
        case .home: "Home"
        case .liveTV: "Live TV"
        case .quickPlay: "Quick Play"
        case .library, .libraryServer: "Library"
        case .nowPlaying: "Now Playing"
        case .captureCard: "Capture Card"
        case .settings: "Settings"
        }
    }

    /// A library item's icon follows the user's choice (`ShellContent.systemImage(for:)`); this is its fallback.
    var systemImage: String {
        switch self {
        case .home: "house"
        case .liveTV: "antenna.radiowaves.left.and.right"
        case .quickPlay: "link"
        case .library: "square.stack"
        case .libraryServer: "server.rack"
        case .nowPlaying: "play.rectangle.on.rectangle"
        case .captureCard: CaptureCardSupport.systemImage
        case .settings: "gearshape"
        }
    }

    var placement: PillPlacement {
        switch self {
        case .captureCard, .settings: .trailing
        case .home, .liveTV, .quickPlay, .library, .libraryServer, .nowPlaying: .main
        }
    }

    /// Home, Now Playing and Settings are always shown; the others can be hidden in Settings. A library item shows
    /// by its own setting instead (Show in Sidebar).
    var isHideable: Bool {
        switch self {
        case .liveTV, .quickPlay, .library, .captureCard: true
        case .home, .nowPlaying, .settings, .libraryServer: false
        }
    }

    /// Whether this device has the pane at all: Capture Card needs a Mac or an iPad.
    @MainActor var isAvailable: Bool {
        self != .captureCard || CaptureCardSupport.isAvailable
    }

    /// Every fixed item this device has, in pill order.
    @MainActor static var availableCases: [ShellItem] {
        allCases.filter(\.isAvailable)
    }

    /// Fixed per item (they follow Consolation's order, where ⌘3 is Capture Card), so hiding never renumbers. Library
    /// items take ⌘7–⌘9 by their order in the sidebar (`ShellModel.shortcutKey(for:)`).
    var shortcutKey: KeyEquivalent? {
        switch self {
        case .home: "1"
        case .liveTV: "2"
        case .quickPlay: "4"
        case .library: "5"
        case .nowPlaying: "6"
        case .captureCard: "3"
        case .settings: ","
        case .libraryServer: nil
        }
    }

    /// The shortcut keys of the first library items in the sidebar, in order.
    static let libraryShortcutKeys: [KeyEquivalent] = ["7", "8", "9"]
}
