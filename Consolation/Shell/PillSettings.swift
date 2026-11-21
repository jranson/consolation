//
//  PillSettings.swift
//  Consolation
//
//  The sidebar items the user hid in Settings, the libraries they show on their own (`SidebarLibraries.swift`), and
//  what the panes have to show (`ShellContent`): one setting for the whole app, shared by every window's shell.
//

import Foundation
import MediaSourceKit
import Observation

@Observable
final class PillSettings {
    private static let hiddenKey = AppIdentifier.scoped("shell.hiddenItems")
    private static let librariesKey = AppIdentifier.scoped("shell.sidebarLibraries")

    private let defaults: UserDefaults

    /// Items the user hid in Settings.
    private(set) var hiddenItems: Set<ShellItem> {
        didSet { defaults.set(hiddenItems.map(\.rawValue).sorted(), forKey: Self.hiddenKey) }
    }

    /// Each library's sidebar choices, by its `SourceID`. A library without an entry isn't shown.
    private(set) var libraryOptions: [SourceID: SidebarLibraryOptions] {
        didSet {
            let stored = Dictionary(uniqueKeysWithValues: libraryOptions.map { ($0.key.raw, $0.value) })
            defaults.set(try? JSONEncoder().encode(stored), forKey: Self.librariesKey)
        }
    }

    /// Reads what the panes have to show from the app's models (`AppModel` attaches it). Reading it inside a view or
    /// an observation tracks those models, so the menu follows tuners and servers being added and playback.
    @ObservationIgnored var readContent: () -> ShellContent = { .everything }
    /// `-ConsolationTestSidebarLibraries YES` (Debug builds, UI tests): every library shows in the sidebar for this
    /// launch, without saving it.
    private var showsEveryLibrary = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let hidden = (defaults.stringArray(forKey: Self.hiddenKey) ?? []).compactMap(ShellItem.init(rawValue:))
        hiddenItems = Set(hidden.filter(\.isHideable))
        let stored = defaults.data(forKey: Self.librariesKey)
            .flatMap { try? JSONDecoder().decode([String: SidebarLibraryOptions].self, from: $0) } ?? [:]
        libraryOptions = Dictionary(uniqueKeysWithValues: stored.map { (SourceID(raw: $0.key), $0.value) })
        #if DEBUG
        showsEveryLibrary = defaults.bool(forKey: "ConsolationTestSidebarLibraries")
        #endif
    }

    /// What the panes have to show, with each library's sidebar choices.
    var content: ShellContent {
        var content = readContent()
        for index in content.libraries.indices {
            content.libraries[index].options = options(for: content.libraries[index].id)
        }
        return content
    }

    /// The items the pill shows, in order: those this device has, not hidden, and with something to show. The
    /// libraries shown on their own follow Library, in Settings order (even while Library itself is hidden).
    var visibleItems: [ShellItem] {
        let content = content
        var items: [ShellItem] = []
        for item in ShellItem.availableCases {
            if !hiddenItems.contains(item) && content.hasContent(item) { items.append(item) }
            if item == .library { items += content.sidebarLibraries.map { .libraryServer($0.id) } }
        }
        return items
    }

    func setHidden(_ item: ShellItem, _ hidden: Bool) {
        guard item.isHideable else { return }
        if hidden { hiddenItems.insert(item) } else { hiddenItems.remove(item) }
    }

    func options(for library: SourceID) -> SidebarLibraryOptions {
        var options = libraryOptions[library] ?? SidebarLibraryOptions()
        if showsEveryLibrary { options.isShown = true }
        return options
    }

    /// Shows or hides a library as its own sidebar item.
    func setShown(_ library: SourceID, _ isShown: Bool) {
        var options = options(for: library)
        options.isShown = isShown
        libraryOptions[library] = options
    }

    /// A letter or digit for a library's icon, or nil for its kind's symbol.
    func setMark(_ library: SourceID, _ mark: String?) {
        var options = options(for: library)
        options.mark = mark
        libraryOptions[library] = options
    }
}
