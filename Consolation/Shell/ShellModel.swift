//
//  ShellModel.swift
//  Consolation
//
//  One window's shell: which pane is showing, its own player view state, and restoring the last pane. Every window
//  (iPad, iPhone Duo and Mac can show several) has its own; hidden sidebar items are app-wide (`PillSettings`).
//

import Foundation
import Observation
import SwiftUI

@Observable
final class ShellModel {
    private static let selectionKey = AppIdentifier.scoped("shell.selection")

    private let defaults: UserDefaults
    private let settings: PillSettings

    /// Identifies the window, e.g. for which one shows the video (`PlayerSession.videoWindow`).
    let id = UUID()

    /// The pane on screen. Every change is saved, so the next launch (or a new window) starts there.
    var selection: ShellItem = .home {
        didSet {
            guard selection != oldValue else { return }
            if selection != .nowPlaying { lastBrowsePane = selection }
            defaults.set(selection.rawValue, forKey: Self.selectionKey)
        }
    }

    /// This window's Zoom to Fill, applied while the video shows here.
    var fillsView = false

    /// Items the user hid in Settings (for every window).
    var hiddenItems: Set<ShellItem> { settings.hiddenItems }

    /// The last pane that isn't Now Playing, used when the player is dismissed and at launch.
    private(set) var lastBrowsePane: ShellItem = .home

    /// Whether the pill has focus (on the Mac, keyboard focus after Esc). Panes don't take focus on appear while it
    /// does, so moving through the pill (selection follows focus on Apple TV, ↑ and ↓ on the Mac) never pulls focus
    /// into a pane.
    var pillHasFocus = false
    /// Bumped to ask the root view to move focus to the selected pill item (e.g. Back from the player on Apple TV).
    private(set) var pillFocusRequest = 0
    /// Bumped to ask the selected pane to take focus (on the Mac, → or Return in the pill).
    private(set) var contentFocusRequest = 0
    /// tvOS: a pane control that takes every direction (Home's Etagere) has focus. Only the region that owns focus is
    /// enabled, so the root view disables the pill meanwhile and the focus engine can never take a left swipe from it.
    /// `focusPill()` clears it.
    var contentHoldsFocus = false
    /// The Settings section to bring into view when Settings next shows ("Edit Home", an empty Home shelf's "go").
    /// Settings clears it once shown.
    var settingsTarget: SettingsSection?
    /// About or Help, opened from the menu bar over this window.
    var presentedSheet: AppSheet?
    /// The Capture Card viewer hid its chrome (video running, pointer resting): the pill hides with it.
    var captureChromeHidden = false
    /// Apple TV: a title the pane shows centered at the top of the screen, level with the collapsed menu's header,
    /// instead of its own large title (Library's Grid view, which leaves its Etagere the room). The pane clears it.
    var televisionPaneTitle: String?
    /// The folders open in Library and in each library's own item, innermost last. Kept while another pane shows, so
    /// coming back finds the same folder.
    var libraryPaths: [ShellItem: [LibraryLocation]] = [:]
    /// The pane whose focus is on something that would play, for Apple TV's multi-view hint (MultiViewHint.swift).
    var playableFocusPane: ShellItem?

    func focusPill() {
        contentHoldsFocus = false
        pillFocusRequest += 1
    }

    /// Moves focus from the pill into the selected pane.
    func focusContent() {
        contentFocusRequest += 1
    }

    /// Selects the pill item `step` places after (or, negative, before) the selected one, without wrapping: ↑ and ↓
    /// in the Mac's pill.
    func selectAdjacentItem(by step: Int) {
        let items = visibleItems
        guard let index = items.firstIndex(of: selection), items.indices.contains(index + step) else { return }
        selection = items[index + step]
    }

    /// How long a pane waits after it is selected before it refreshes from the network. On Apple TV the selection
    /// follows focus through the pill, so moving through it never starts a refresh; elsewhere a pane is selected on
    /// purpose and refreshes at once.
    static var paneRefreshDelay: Duration {
        #if os(tvOS)
        .milliseconds(500)
        #else
        .zero
        #endif
    }

    /// Play/Pause on the Siri Remote outside the player: while something plays, it dismisses the mini player; otherwise
    /// it belongs to the pane (Home plays the Active ShelfCard).
    static func playPauseDismissesMiniPlayer(isPlaying: Bool, selection: ShellItem) -> Bool {
        isPlaying && selection != .nowPlaying
    }

    /// Apple TV: whether the open menu closes into the selected pane now. Only when it opened (or stayed open) on its
    /// own because that pane had nothing to focus (`awaitsPane`), focus is still on the pane's item, and the pane has
    /// something to focus now (Live TV's channels arrived).
    static func closesMenuForReadyPane(awaitsPane: Bool, isMenuOpen: Bool, focused: ShellItem?,
                                       selection: ShellItem, paneTakesFocus: Bool) -> Bool {
        awaitsPane && isMenuOpen && focused == selection && paneTakesFocus
    }

    /// Shows Settings at one of its sections.
    func openSettings(_ section: SettingsSection) {
        settingsTarget = section
        selection = .settings
    }

    init(settings: PillSettings, defaults: UserDefaults = .standard) {
        self.settings = settings
        self.defaults = defaults
        let saved = defaults.string(forKey: Self.selectionKey).flatMap(ShellItem.init(rawValue:)) ?? .home
        selection = Self.restorable(saved, hidden: settings.hiddenItems, content: settings.content)
        lastBrowsePane = selection
    }

    /// The items the pill shows, in order: not hidden, and with something to show (`ShellContent`).
    var visibleItems: [ShellItem] { settings.visibleItems }

    /// An item's name in the menu ("Libraries" with more than one library server).
    func title(for item: ShellItem) -> LocalizedStringResource {
        settings.content.title(for: item)
    }

    /// The selected pane left the menu (hidden in Settings, its last source removed, playback ended): Now Playing
    /// returns to the last pane, anything else goes Home.
    func leaveSelectionIfNotVisible() {
        let items = visibleItems
        guard !items.contains(selection) else { return }
        selection = selection == .nowPlaying && items.contains(lastBrowsePane) ? lastBrowsePane : .home
    }

    /// An item's icon in the menu: a library item's own (`SidebarLibrary.systemImage`).
    func systemImage(for item: ShellItem) -> String {
        settings.content.systemImage(for: item)
    }

    /// An item's ⌘ shortcut: the fixed panes' own, and ⌘7–⌘9 for the first three libraries in the sidebar.
    func shortcutKey(for item: ShellItem) -> KeyEquivalent? {
        if let key = item.shortcutKey { return key }
        let libraries = visibleItems.filter { $0.librarySource != nil }
        guard let index = libraries.firstIndex(of: item), index < ShellItem.libraryShortcutKeys.count else {
            return nil
        }
        return ShellItem.libraryShortcutKeys[index]
    }

    func setHidden(_ item: ShellItem, _ hidden: Bool) {
        settings.setHidden(item, hidden)
    }

    /// Restores a window's own saved pane (iPad and iPhone Duo bring windows back with their state).
    func restore(_ rawValue: String?) {
        guard let item = rawValue.flatMap(ShellItem.init(rawValue:)) else { return }
        selection = Self.restorable(item, hidden: hiddenItems, content: settings.content)
    }

    /// Now Playing is never restored (nothing plays at launch), and a hidden item, one this device doesn't have, or
    /// one with nothing to show (Live TV without a tuner), falls back to Home.
    static func restorable(_ item: ShellItem, hidden: Set<ShellItem>,
                           content: ShellContent = .everything) -> ShellItem {
        if item == .nowPlaying || hidden.contains(item) || !item.isAvailable || !content.hasContent(item) {
            return .home
        }
        return item
    }
}
