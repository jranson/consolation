//
//  LibraryFolderView.swift
//  Consolation
//
//  One folder of a library in Menu view: its subfolders open in place, and its videos and channels play. The list
//  reads the next page as its last row comes on screen, so long folders (hundreds of recordings) load as they scroll.
//

import MediaSourceKit
import PlaybackKit
import SwiftUI

struct LibraryFolderView: View {
    let location: LibraryLocation
    /// Opens a subfolder.
    let open: (LibraryLocation) -> Void
    /// Switches the library to its other view (Apple TV's long press).
    let switchStyle: (LibraryViewStyle) -> Void

    @Environment(SourceRegistry.self) private var registry
    @Environment(PlayerSession.self) private var session
    @Environment(ShellModel.self) private var shell

    /// How many entries one read asks for.
    static let pageSize = 100

    @State private var items: [MediaItem]?
    /// The next page to read, while the folder has more.
    @State private var next: PageRequest?
    @State private var isLoadingMore = false
    @State private var failure: String?
    @State private var playing: MediaItemID?
    /// The row with focus, for the multi-view hint.
    @FocusState private var focusedItem: MediaItemID?

    var body: some View {
        Group {
            if let items {
                if items.isEmpty {
                    Text("Nothing here yet.").foregroundStyle(.secondary)
                        .holdsFocusForBack()
                        .contextMenu { viewItems }
                } else {
                    list(items)
                }
            } else if failure == nil {
                ProgressView()
                    .holdsFocusForBack()
            }
            if let failure {
                VStack(alignment: .leading, spacing: 12) {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Button("Try Again") { Task { await retry() } }
                }
            }
        }
        .task { await load() }
    }

    private func list(_ items: [MediaItem]) -> some View {
        List {
            ForEach(items) { item in
                LibraryItemRow(item: item, isStarting: playing == item.id) { select(item) }
                    .focused($focusedItem, equals: item.id)
                    .contextMenu { itemMenu(for: item) }
                    .onAppear {
                        if item.id == items.last?.id { Task { await loadMore() } }
                    }
            }
            if next != nil {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .onAppear { Task { await loadMore() } }
            }
        }
        .listStyle(.plain)
        .focusLiftRoom()
        .reportsPlayableFocus(focusedItemPlays(in: items), in: .library)
    }

    /// The focused row is a video or channel, not a folder, for the multi-view hint.
    private func focusedItemPlays(in items: [MediaItem]) -> Bool {
        guard let focusedItem, let item = items.first(where: { $0.id == focusedItem }) else { return false }
        return !item.opensInPlace
    }

    private func load() async {
        failure = nil
        guard let source = registry.librarySource(location.source) else {
            failure = String(localized: "This server was removed.")
            return
        }
        do {
            let page = try await source.children(of: location.parent, page: PageRequest(limit: Self.pageSize))
            items = page.items
            next = page.next
        } catch {
            await registry.updateStatuses()
            failure = LibraryStarter.message(for: error, status: registry.status(of: location.source))
        }
    }

    /// Reads the next page, once at a time. A failure keeps what is listed and offers Try Again.
    private func loadMore() async {
        guard let request = next, !isLoadingMore, let source = registry.librarySource(location.source) else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await source.children(of: location.parent, page: request)
            let known = Set((items ?? []).map(\.id))
            items = (items ?? []) + page.items.filter { !known.contains($0.id) }
            next = page.next
        } catch {
            failure = LibraryStarter.message(for: error, status: registry.status(of: location.source))
        }
    }

    private func retry() async {
        if items == nil || next == nil {
            await load()
        } else {
            failure = nil
            await loadMore()
        }
    }

    private func select(_ item: MediaItem) {
        if item.opensInPlace {
            open(LibraryLocation(source: location.source, parent: item.id, title: item.title))
        } else {
            start(item)
        }
    }

    /// The long press: on a video or channel, while something plays, Add to Multi-view first (Apple TV focuses
    /// it), then Play Solo; otherwise Play. Folders open on Select. Apple TV adds the view switch after them.
    @ViewBuilder private func itemMenu(for item: MediaItem) -> some View {
        if !item.opensInPlace {
            if session.isActive {
                Button("Add to Multi-view", systemImage: "plus.rectangle.on.rectangle") { start(item, asTile: true) }
                Button("Play Solo", systemImage: "play") { start(item) }
            } else {
                Button("Play", systemImage: "play") { start(item) }
            }
            #if os(tvOS)
            Divider()
            #endif
        }
        viewItems
    }

    @ViewBuilder private var viewItems: some View {
        #if os(tvOS)
        LibraryViewSwitchItems(style: .menu, switchTo: switchStyle)
        #endif
    }

    private func start(_ item: MediaItem, asTile: Bool = false) {
        playing = item.id
        let starter = LibraryStarter(registry: registry, session: session, shell: shell, source: location.source)
        Task {
            defer { playing = nil }
            if let message = await starter.start(item, asTile: asTile) {
                failure = message
            } else {
                failure = nil
            }
        }
    }
}

extension View {
    /// Apple TV: a folder with nothing to select (empty, or still loading) keeps focus here, so Back reaches the
    /// Library pane and closes the folder. With nothing focused, Back would go to the system and leave the app.
    @ViewBuilder
    func holdsFocusForBack() -> some View {
        #if os(tvOS)
        focusable().accessibilityIdentifier("library.placeholder")
        #else
        self
        #endif
    }
}
