//
//  LibraryGridView.swift
//  Consolation
//
//  One folder of a library in Grid view: an Etagere with a shelf for each of the folder's subfolders (at a Bullpen
//  server's top level: Live TV, Keep Watching, Recordings, Series, Videos, Bookmarks), holding that subfolder's
//  first entries, and a first shelf for the folder's own videos and channels. Cards show the server's artwork, like
//  Home's. A shelf with more entries than it shows ends with a See All card that opens the subfolder. "Go" plays a
//  video or channel and opens a folder in place; Back closes this folder.
//

import EtagereKit
import MediaSourceKit
import PlaybackKit
import SwiftUI

struct LibraryGridView: View {
    let location: LibraryLocation
    /// Opens a subfolder.
    let open: (LibraryLocation) -> Void
    /// Back, Esc or controller B in the Etagere.
    let close: () -> Void
    /// Switches the library to its other view (Apple TV's long press).
    let switchStyle: (LibraryViewStyle) -> Void

    @Environment(SourceRegistry.self) private var registry
    @Environment(PlayerSession.self) private var session
    @Environment(ShellModel.self) private var shell
    @Environment(HomeSettings.self) private var settings
    @Environment(GameControllers.self) private var controllers

    @State private var model = VideoEtagereModel(shelves: [], configuration: EtagereConfiguration())
    /// What each card stands for: the item it plays, or the folder it opens.
    @State private var items: [VideoCard.ID: MediaItem] = [:]
    @State private var isLoaded = false
    @State private var failure: String?
    @State private var containerSize: CGSize?
    @FocusState private var isFocused: Bool
    @Environment(\.shellLayout) private var layout

    /// Settings › Home's Etagere choices, fitted to the Grid (`LibraryGridLayout`).
    private var configuration: EtagereConfiguration {
        LibraryGridLayout.configuration(base: settings.etagereConfiguration(containerWidth: containerSize?.width),
                                        size: containerSize, isTelevision: layout == .television)
    }

    var body: some View {
        Group {
            if isLoaded {
                etagere
            } else if failure == nil {
                ProgressView()
                    .holdsFocusForBack()
                    .contextMenu { viewItems }
            }
            if let failure {
                VStack(alignment: .leading, spacing: 12) {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    if !isLoaded { Button("Try Again") { Task { await load() } } }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { containerSize = $0 }
        .onChange(of: configuration, initial: true) { _, new in
            if model.configuration != new { model.configuration = new }
        }
        .task { await load() }
    }

    private var etagere: some View {
        etagereWithMenus
            .focused($isFocused)
            .background { LibraryGridPlayableFocus(model: model, items: items, isFocused: isFocused) }
            .accessibilityIdentifier("library.grid")
            .onAppear(perform: takeFocus)
            .onChange(of: shell.contentFocusRequest) { isFocused = true }
            .onDisappear { shell.contentHoldsFocus = false }
            #if os(tvOS)
            .onChange(of: isFocused) { _, focused in shell.contentHoldsFocus = focused }
            #endif
    }

    private var plainEtagere: VideoEtagere {
        VideoEtagere(model: model, onActivate: activate, onExit: close)
            .onEtagerePlayPause(dismissMiniPlayer)
            .etagereGamepad(controllers.gamepad, requiresFocus: GameControllers.etagereRequiresFocus)
    }

    /// The long press on a card. Mac, iPad and iPhone: each card's own menu. Apple TV: the Active ShelfCard's
    /// actions, then a separator, the view switch and Cancel.
    @ViewBuilder private var etagereWithMenus: some View {
        #if os(tvOS)
        plainEtagere.contextMenu {
            LibraryGridActiveMenu(model: model, items: items, session: session, start: start,
                                  switchStyle: switchStyle)
        }
        #else
        plainEtagere.etagereContextMenu { card in
            if let item = items[card.id], !item.opensInPlace {
                if session.isActive {
                    EtagereAction(String(localized: "Add to Multi-view"), systemImage: "plus.rectangle.on.rectangle") {
                        start(item, asTile: true)
                    }
                    EtagereAction(String(localized: "Play Solo"), systemImage: "play") { start(item, asTile: false) }
                } else {
                    EtagereAction(String(localized: "Play"), systemImage: "play") { start(item, asTile: false) }
                }
            }
        }
        #endif
    }

    @ViewBuilder private var viewItems: some View {
        #if os(tvOS)
        LibraryViewSwitchItems(style: .grid, switchTo: switchStyle)
        #endif
    }

    // MARK: - Loading

    private func load() async {
        failure = nil
        guard let source = registry.librarySource(location.source) else {
            failure = String(localized: "This server was removed.")
            return
        }
        do {
            let children = try await source.children(of: location.parent,
                                                      page: PageRequest(limit: LibraryFolderView.pageSize)).items
            let folders = children.filter(\.opensInPlace)
            let contents = await Self.contents(of: folders, in: source)
            let built = LibraryGridShelves(location: location, videos: children.filter { !$0.opensInPlace },
                                           folders: folders, contents: contents)
            items = built.items
            model.replaceShelves(built.shelves)
            isLoaded = true
        } catch {
            await registry.updateStatuses()
            failure = LibraryStarter.message(for: error, status: registry.status(of: location.source))
        }
    }

    /// Each folder's first entries, read side by side; nil for a folder that couldn't be read.
    private static func contents(of folders: [MediaItem],
                                 in source: any LibraryServerSource) async -> [MediaItemID: Page<MediaItem>?] {
        await withTaskGroup(of: (MediaItemID, Page<MediaItem>?).self) { group in
            for folder in folders {
                group.addTask {
                    (folder.id, try? await source.children(of: folder.id,
                                                           page: PageRequest(limit: LibraryGridShelves.shelfLimit)))
                }
            }
            var pages: [MediaItemID: Page<MediaItem>?] = [:]
            for await (id, page) in group { pages[id] = page }
            return pages
        }
    }

    // MARK: - Actions

    private func activate(_ card: VideoCard) {
        guard let item = items[card.id] else { return }
        if item.opensInPlace {
            open(LibraryLocation(source: location.source, parent: item.id, title: item.title))
        } else {
            start(item, asTile: false)
        }
    }

    private func start(_ item: MediaItem, asTile: Bool) {
        let starter = LibraryStarter(registry: registry, session: session, shell: shell, source: location.source)
        Task { failure = await starter.start(item, asTile: asTile) }
    }

    /// Apple TV's Play/Pause reaches the Etagere first: while something plays, it dismisses the mini player.
    private func dismissMiniPlayer() -> Bool {
        guard ShellModel.playPauseDismissesMiniPlayer(isPlaying: session.isActive, selection: shell.selection) else {
            return false
        }
        session.stop()
        return true
    }

    /// Mac and iPad keyboards: the arrows work at once, unless the pill has focus. Apple TV moves focus itself.
    private func takeFocus() {
        #if !os(tvOS)
        if !shell.pillHasFocus { isFocused = true }
        #endif
    }
}

/// The shelves of one folder in Grid view, and what each card stands for.
struct LibraryGridShelves {
    /// How many entries a folder's shelf shows before its See All card.
    static let shelfLimit = 40
    static let videosShelfID = "library.videos"

    private(set) var shelves: [VideoShelf] = []
    private(set) var items: [VideoCard.ID: MediaItem] = [:]

    /// - Parameters:
    ///   - videos: the folder's own videos and channels, the first shelf.
    ///   - folders: its subfolders, a shelf each, in the server's order.
    ///   - contents: each subfolder's first page; nil (or missing) when it couldn't be read.
    init(location: LibraryLocation, videos: [MediaItem], folders: [MediaItem],
         contents: [MediaItemID: Page<MediaItem>?]) {
        if !videos.isEmpty {
            shelves.append(VideoShelf(id: Self.videosShelfID, title: location.title, cards: cards(for: videos)))
        }
        for folder in folders {
            let page = contents[folder.id].flatMap(\.self)
            var cards = cards(for: page?.items ?? [])
            if page?.next != nil {
                // The folder itself, as the shelf's last card: it opens the folder with everything in it.
                var seeAll = folder
                seeAll.title = String(localized: "See All")
                seeAll.subtitle = folder.title
                let card = VideoCard.make(from: seeAll)
                items[card.id] = folder
                cards.append(card)
            }
            let empty = page == nil ? String(localized: "Couldn't read this from the server.")
                : String(localized: "Nothing here yet.")
            shelves.append(VideoShelf(id: folder.cardID, title: folder.title, cards: cards, emptyMessage: empty))
        }
    }

    private mutating func cards(for entries: [MediaItem]) -> [VideoCard] {
        var seen = Set<VideoCard.ID>()
        return entries.compactMap { item in
            let card = VideoCard.make(from: item)
            // A shelf never repeats a card.
            guard seen.insert(card.id).inserted else { return nil }
            items[card.id] = item
            return card
        }
    }
}

/// Reads the Active ShelfCard when the menu is built, so the view doesn't render again on every rotation.
private struct LibraryGridActiveMenu: View {
    let model: VideoEtagereModel
    let items: [VideoCard.ID: MediaItem]
    let session: PlayerSession
    let start: (MediaItem, Bool) -> Void
    let switchStyle: (LibraryViewStyle) -> Void

    var body: some View {
        if case .card(let card) = model.activation, let item = items[card.id], !item.opensInPlace {
            LibraryGridPlayActions(item: item, session: session, start: start)
            Divider()
        }
        LibraryViewSwitchItems(style: .grid, switchTo: switchStyle)
    }
}

/// While something plays, Add to Multi-view first (Apple TV focuses it), then Play Solo; otherwise Play.
private struct LibraryGridPlayActions: View {
    let item: MediaItem
    let session: PlayerSession
    let start: (MediaItem, Bool) -> Void

    var body: some View {
        if session.isActive {
            Button("Add to Multi-view", systemImage: "plus.rectangle.on.rectangle") { start(item, true) }
            Button("Play Solo", systemImage: "play") { start(item, false) }
        } else {
            Button("Play", systemImage: "play") { start(item, false) }
        }
    }
}

/// Reports whether the Active ShelfCard would play while the Etagere has focus (the multi-view hint).
private struct LibraryGridPlayableFocus: View {
    let model: VideoEtagereModel
    let items: [VideoCard.ID: MediaItem]
    let isFocused: Bool

    var body: some View {
        Color.clear.reportsPlayableFocus(isFocused && activeCardPlays, in: .library)
    }

    private var activeCardPlays: Bool {
        guard case .card(let card) = model.activation, let item = items[card.id] else { return false }
        return !item.opensInPlace
    }
}
