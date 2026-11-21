//
//  LibraryView.swift
//  Consolation
//
//  The Library pane: the library servers (Bullpen) to browse, and the other sources added. Folders open in place,
//  with their own path; Back (Apple TV's Menu, Esc, the Back button) closes the innermost folder before it reaches
//  the shell, which moves focus to the pill. Each library shows in its own view, Menu or Grid
//  (`LibraryViewPreferences`): the header's pillbox switches it on the Mac, iPad and iPhone, a long press on Apple TV.
//  A library shown in the sidebar is the same view with a `root`: it opens straight into that library, and Back at its
//  top level goes to the menu. Each pane keeps its own folders (`ShellModel.libraryPaths`) while another one shows.
//

import MediaSourceKit
import SwiftUI

/// A folder open in the Library pane: a source, and an item in it (nil for its top level).
struct LibraryLocation: Hashable {
    let source: SourceID
    let parent: MediaItemID?
    let title: String
}

extension EnvironmentValues {
    /// The pane a library view is in: Library, or a library's own sidebar item. Its rows report focus for that pane
    /// (the multi-view hint).
    @Entry var libraryPane: ShellItem = .library
}

struct LibraryView: View {
    /// A library shown in the sidebar: the pane opens straight into it. Nil for the Library pane.
    var root: SourceID?

    @Environment(SourceStore.self) private var sources
    @Environment(SourceRegistry.self) private var registry
    @Environment(ShellModel.self) private var shell
    @Environment(LibraryViewPreferences.self) private var views
    @Environment(\.shellLayout) private var layout
    @FocusState private var focusedRow: String?

    /// The pane this view is.
    private var pane: ShellItem { root.map { .libraryServer($0) } ?? .library }

    /// The folders open in this pane, innermost last; a library's own pane starts at its top level (`rootLocation`).
    private var path: [LibraryLocation] {
        get { shell.libraryPaths[pane] ?? [] }
        nonmutating set { shell.libraryPaths[pane] = newValue }
    }

    /// A library's own pane: its top level.
    private var rootLocation: LibraryLocation? {
        guard let root else { return nil }
        let name = registry.librarySource(root)?.name ?? String(localized: shell.title(for: pane))
        return LibraryLocation(source: root, parent: nil, title: name)
    }

    /// The folder on screen; nil for the Library pane's list of servers.
    private var location: LibraryLocation? { path.last ?? rootLocation }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if televisionGridTitle == nil { header }
            if let location {
                folder(location)
            } else {
                serverList
            }
            if televisionGridTitle == nil { Spacer(minLength: 0) }
        }
        // Apple TV's Grid takes the pane's whole width and height, its title at the top of the screen.
        .padding(televisionGridTitle == nil ? layout.contentPadding : 0)
        .modifier(TelevisionGridBottomMargin(isActive: televisionGridTitle != nil))
        .onChange(of: televisionGridTitle, initial: true) { _, title in shell.televisionPaneTitle = title }
        .onDisappear { shell.televisionPaneTitle = nil }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.libraryPane, pane)
        #if os(tvOS)
        .onExitCommand(perform: path.isEmpty ? nil : { path.removeLast() })
        #endif
        // The pill handing focus back (Back or Select in it on Apple TV).
        .onChange(of: shell.contentFocusRequest) { focusedRow = location == nil ? firstRowID : nil }
        // A server removed in Settings closes its folders; one added starts in the view chosen last.
        .onChange(of: registry.librarySources.map(\.id), initial: true) { _, ids in
            path.removeAll { !ids.contains($0.source) }
            views.adopt(ids)
        }
    }

    /// A folder in its library's view. Switching views keeps the folder open.
    @ViewBuilder private func folder(_ location: LibraryLocation) -> some View {
        let open: (LibraryLocation) -> Void = { path.append($0) }
        let switchStyle: (LibraryViewStyle) -> Void = { views.set($0, for: location.source) }
        switch views.style(for: location.source) {
        case .menu:
            LibraryFolderView(location: location, open: open, switchStyle: switchStyle)
                .id(location)
        case .grid:
            LibraryGridView(location: location, open: open, close: closeFolder, switchStyle: switchStyle)
                .id(location)
        }
    }

    /// Apple TV in Grid view: the folder's title, shown centered at the top of the screen instead of the pane's own
    /// large title, so the Etagere fits three shelves.
    private var televisionGridTitle: String? {
        guard layout == .television, let location, views.style(for: location.source) == .grid
        else { return nil }
        return location.title
    }

    /// Back in Grid view: closes the folder, or at a library's own top level goes to the menu.
    private func closeFolder() {
        if path.isEmpty { shell.focusPill() } else { path.removeLast() }
    }

    /// Apple TV's Grid reaches into most of the screen's bottom safe area, which would otherwise sit empty under its
    /// last shelf: the cards grow to fill it, and stay `margin` above the screen's edge.
    private struct TelevisionGridBottomMargin: ViewModifier {
        let isActive: Bool
        static let margin: CGFloat = 20

        func body(content: Content) -> some View {
            if isActive {
                content
                    .padding(.bottom, Self.margin)
                    .ignoresSafeArea(.container, edges: .bottom)
            } else {
                content
            }
        }
    }

    @ViewBuilder private var header: some View {
        if layout == .compact, viewPill != nil {
            VStack(alignment: .leading, spacing: 10) {
                title
                viewPill
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                title
                Spacer()
                viewPill
            }
        }
    }

    private var title: some View {
        HStack(spacing: 16) {
            #if !os(tvOS)
            if !path.isEmpty {
                Button("Back", systemImage: "chevron.backward") { path.removeLast() }
                    .labelStyle(.iconOnly)
            }
            #endif
            Text(location?.title ?? String(localized: shell.title(for: .library)))
                .font(.largeTitle.bold())
                .lineLimit(1)
        }
    }

    /// Inside a library on the Mac, iPad and iPhone: the Menu and Grid pillbox. Apple TV switches with a long press.
    private var viewPill: LibraryViewPill? {
        #if os(tvOS)
        nil
        #else
        guard let source = location?.source else { return nil }
        return LibraryViewPill(style: views.style(for: source)) { views.set($0, for: source) }
        #endif
    }

    private var firstRowID: String {
        registry.librarySources.first?.id.raw ?? "add-source"
    }

    private var serverList: some View {
        VStack(alignment: .leading, spacing: 16) {
            if registry.librarySources.isEmpty && sources.hdHomeRuns.isEmpty {
                Text("No sources yet.").foregroundStyle(.secondary)
            }
            ForEach(registry.librarySources, id: \.id) { source in
                Button {
                    path.append(LibraryLocation(source: source.id, parent: nil, title: source.name))
                } label: {
                    Label(source.name, systemImage: "server.rack")
                }
                .focused($focusedRow, equals: source.id.raw)
            }
            ForEach(sources.hdHomeRuns) { config in
                Label(config.displayName, systemImage: "antenna.radiowaves.left.and.right")
                    .foregroundStyle(.secondary)
            }
            Button("Add Source…") { shell.selection = .settings }
                .focused($focusedRow, equals: "add-source")
            if registry.librarySources.isEmpty {
                Text("Add a Bullpen server in Settings to browse its recordings and library.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
