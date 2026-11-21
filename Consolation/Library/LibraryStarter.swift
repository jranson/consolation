//
//  LibraryStarter.swift
//  Consolation
//
//  Playing a library item from either of a library's views (Menu or Grid): resolve it through its server, play it
//  or add it as a multi-view tile, and open the player. A bookmark to a YouTube video plays in YouTube's embed
//  instead, and never as a multi-view tile.
//

import MediaSourceKit
import PlaybackKit
import SwiftUI

struct LibraryStarter {
    let registry: SourceRegistry
    let session: PlayerSession
    let shell: ShellModel
    let source: SourceID

    /// Starts `item`, or with `asTile`, adds it as a multi-view tile (or plays it, if playback stopped meanwhile).
    /// Returns what to tell the user when it couldn't start, nil otherwise.
    func start(_ item: MediaItem, asTile: Bool = false) async -> String? {
        do {
            guard let playback = try await registry.libraryPlayback(for: item.id) else { return nil }
            switch playback {
            case .media(let media):
                if asTile {
                    await session.addToMultiView(.media(media))
                } else {
                    session.play(media)
                }
            case .hostedVideo where asTile && session.isActive:
                return PlayerSession.hostedVideoTileMessage
            case .hostedVideo:
                session.play(playback.target)
            }
            shell.selection = .nowPlaying
            return nil
        } catch {
            return Self.message(for: error, status: registry.status(of: source))
        }
    }

    static func message(for error: any Error, status: SourceStatus) -> String {
        if let mapping = error as? PlaybackMappingError { return mapping.message }
        switch status {
        case .unreachable(let reason) where !reason.isEmpty: return reason
        case .authRequired: return String(localized: "This server requires sign-in.")
        case .localNetworkDenied: return String(localized: "Local Network access is off.")
        default: break
        }
        if case MediaSourceError.notFound = error { return String(localized: "This isn't on the server any more.") }
        return String(localized: "Couldn't read this from the server.")
    }
}

/// Apple TV's long press, after an item's own actions: switching the library to its other view, and Cancel.
struct LibraryViewSwitchItems: View {
    let style: LibraryViewStyle
    let switchTo: (LibraryViewStyle) -> Void

    var body: some View {
        Button(String(localized: style.switchTitle), systemImage: style.switchSystemImage) { switchTo(style.other) }
        Button("Cancel", role: .cancel) {}
    }
}

/// iPhone, iPad and Mac: the Menu and Grid pillbox in the library's header.
struct LibraryViewPill: View {
    let style: LibraryViewStyle
    let choose: @MainActor @Sendable (LibraryViewStyle) -> Void

    var body: some View {
        Picker("View", selection: Binding(get: { style }, set: choose)) {
            ForEach(LibraryViewStyle.allCases) { style in
                Text(style.label).tag(style)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier("library.viewStyle")
    }
}
