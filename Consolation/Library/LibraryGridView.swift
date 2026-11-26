//
//  LibraryGridView.swift
//  Consolation
//
//  One folder of a library in Grid view: an Etagere with a shelf for each of the folder's subfolders (at a Bullpen
//  server's top level: Live TV, Keep Watching, Recordings, Series, Videos, Bookmarks), holding that subfolder's
//  first entries, and a first shelf for the folder's own videos and channels. Cards show the server's artwork, like
//  Home's. A shelf with more entries than it shows ends with a See All card that opens the subfolder. "Go" plays a
//  video or channel and opens a folder in place; Back closes this folder. The quick filters and the sort apply here
//  too (`LibraryGridShelves`): above the shelves on the Mac, iPad and iPhone, and in the long-press menu on Apple TV,
//  where the ring of shelves has no edge for focus to leave by.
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
    @Environment(LibraryViewPreferences.self) private var views
    @Environment(ResumeStore.self) private var resumePositions

    @State private var model = VideoEtagereModel(shelves: [], configuration: EtagereConfiguration())
    /// What each card stands for: the item it plays, or the folder it opens.
    @State private var items: [VideoCard.ID: MediaItem] = [:]
    @State private var contents: LibraryGridContents?
    @State private var hasVideos = false
    @State private var filter: LibraryFilter = .all
    #if os(tvOS)
    @State private var choosesSort = false
    @State private var choosesFilter = false
    #endif
    @State private var isLoaded = false
    @State private var failure: String?
    @State private var containerWidth: CGFloat?
    @FocusState private var isFocused: Bool
    @Environment(\.shellLayout) private var layout

    /// Settings › Home's Etagere choices, fitted to the Grid (`LibraryGridLayout`).
    private var configuration: EtagereConfiguration {
        LibraryGridLayout.configuration(base: settings.etagereConfiguration(containerWidth: containerWidth),
                                        isTelevision: layout == .television)
    }

    private var sort: LibrarySort { views.sort(for: location.source) }

    /// The whole folder is needed: it is sorted by something other than the server's order, or filtered.
    private var readsEverything: Bool { sort != .server || filter != .all }

    var body: some View {
        Group {
            if isLoaded {
                VStack(alignment: .leading, spacing: 8) {
                    #if !os(tvOS)
                    if hasVideos {
                        LibraryArrangementBar(filter: $filter, sort: sort) { views.setSort($0, for: location.source) }
                    }
                    #endif
                    etagere
                }
            } else if failure == nil {
                ProgressView()
                    .holdsFocusForBack()
                    .contextMenu { viewItems }
            }
            if let failure {
                VStack(alignment: .leading, spacing: 12) {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    if !isLoaded { Button("Try Again") { Task { await arrange() } } }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
        .onChange(of: configuration, initial: true) { _, new in
            if model.configuration != new { model.configuration = new }
        }
        .task(id: LibraryArrangementKey(sort: sort, filter: filter)) { await arrange() }
        // The server said its library changed (a recording ended, a new item): read the folder again.
        .onChange(of: registry.libraryRevisions[location.source]) {
            Task {
                await load(complete: readsEverything)
                rebuild()
            }
        }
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
            .modifier(LibraryArrangementDialogs(choosesSort: $choosesSort, choosesFilter: $choosesFilter,
                                                filter: $filter, sort: sort) { option in
                views.setSort(option, for: location.source)
            })
            #endif
    }

    private var plainEtagere: VideoEtagere {
        VideoEtagere(model: model, onActivate: activate, onExit: close)
            .onEtagerePlayPause(dismissMiniPlayer)
            .etagereGamepad(controllers.gamepad, requiresFocus: GameControllers.etagereRequiresFocus)
    }

    /// The long press on a card: its play actions. Apple TV adds a divider, the view switch and Cancel, on an empty
    /// shelf's placeholder too.
    private var etagereWithMenus: VideoEtagere {
        #if os(tvOS)
        plainEtagere.etagereContextMenu { card in
            playActions(for: card)
            EtagereAction.divider
            arrangementActions
            EtagereAction.divider
            viewActions
        } emptyShelf: { _ in
            arrangementActions
            EtagereAction.divider
            viewActions
        }
        #else
        plainEtagere.etagereContextMenu { card in playActions(for: card) }
        #endif
    }

    /// While something plays, Add to Multi-view first (Apple TV focuses it), then Play Solo; otherwise Play. None for
    /// a folder, which opens in place.
    @EtagereActionBuilder private func playActions(for card: VideoCard) -> [EtagereAction] {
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

    #if os(tvOS)
    /// Apple TV's sort and filter choosers, each naming its current choice.
    @EtagereActionBuilder private var arrangementActions: [EtagereAction] {
        if hasVideos {
            EtagereAction(String(localized: "Sort: \(String(localized: sort.label))"),
                          systemImage: "arrow.up.arrow.down") { choosesSort = true }
            EtagereAction(String(localized: "Show: \(String(localized: filter.label))"),
                          systemImage: "line.3.horizontal.decrease") { choosesFilter = true }
        }
    }
    #endif

    /// "Switch to Menu View" and Cancel (Apple TV).
    @EtagereActionBuilder private var viewActions: [EtagereAction] {
        let style = LibraryViewStyle.grid
        EtagereAction(String(localized: style.switchTitle), systemImage: style.switchSystemImage) {
            switchStyle(style.other)
        }
        EtagereAction(String(localized: "Cancel"), role: .cancel) {}
    }

    @ViewBuilder private var viewItems: some View {
        #if os(tvOS)
        LibraryViewSwitchItems(style: .grid, switchTo: switchStyle)
        #endif
    }

    // MARK: - Loading

    /// Reads the folder, all of it when sorted or filtered (an order or a filter over part of it would mislead),
    /// and lays out its shelves.
    private func arrange() async {
        if contents == nil || (readsEverything && contents?.isComplete == false) {
            await load(complete: readsEverything)
        }
        rebuild()
    }

    private func load(complete: Bool) async {
        failure = nil
        guard let source = registry.librarySource(location.source) else {
            failure = String(localized: "This server was removed.")
            return
        }
        do {
            contents = try await LibraryGridContents.read(location.parent, in: source, complete: complete)
        } catch is CancellationError {
            return
        } catch {
            await registry.updateStatuses()
            failure = LibraryStarter.message(for: error, status: registry.status(of: location.source))
        }
    }

    private func rebuild() {
        guard let contents else { return }
        let built = LibraryGridShelves(location: location, videos: contents.videos, folders: contents.folders,
                                       contents: contents.pages, sort: sort, filter: filter,
                                       progress: resumePositions.progress(of:))
        items = built.items
        hasVideos = built.hasVideos
        model.replaceShelves(built.shelves)
        isLoaded = true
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

/// Reports whether the Active ShelfCard would play while the Etagere has focus (the multi-view hint).
private struct LibraryGridPlayableFocus: View {
    let model: VideoEtagereModel
    let items: [VideoCard.ID: MediaItem]
    let isFocused: Bool
    @Environment(\.libraryPane) private var libraryPane

    var body: some View {
        Color.clear.reportsPlayableFocus(isFocused && activeCardPlays, in: libraryPane)
    }

    private var activeCardPlays: Bool {
        guard case .card(let card) = model.activation, let item = items[card.id] else { return false }
        return !item.opensInPlace
    }
}
