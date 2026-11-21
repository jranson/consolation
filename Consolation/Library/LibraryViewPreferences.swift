//
//  LibraryViewPreferences.swift
//  Consolation
//
//  How each library shows its folders: Menu (a list) or Grid (an Etagere, one shelf per folder). Each library keeps
//  its own choice on this device, and a library added later starts with the style chosen last. Each library also
//  keeps the order its folders list in, in Menu view (`LibrarySort`).
//

import Foundation
import MediaSourceKit
import Observation

enum LibraryViewStyle: String, CaseIterable, Identifiable {
    case menu
    case grid

    var id: String { rawValue }

    var label: LocalizedStringResource {
        switch self {
        case .menu: "Menu"
        case .grid: "Grid"
        }
    }

    /// Apple TV's long-press item that switches to the other style.
    var switchTitle: LocalizedStringResource {
        switch self {
        case .menu: "Switch to Grid View"
        case .grid: "Switch to Menu View"
        }
    }

    var other: LibraryViewStyle { self == .menu ? .grid : .menu }

    /// The switch item's symbol: the style it switches to.
    var switchSystemImage: String { self == .menu ? "square.grid.2x2" : "list.bullet" }
}

@Observable
final class LibraryViewPreferences {
    static let stylesKey = AppIdentifier.scoped("library.viewStyles")
    static let lastStyleKey = AppIdentifier.scoped("library.lastViewStyle")
    static let defaultStyle: LibraryViewStyle = .menu
    static let sortsKey = AppIdentifier.scoped("library.sorts")

    /// Each library's style, by `SourceID.raw`.
    private(set) var styles: [String: LibraryViewStyle]
    /// The style chosen most recently, in any library: a new library starts with it.
    private(set) var lastChosen: LibraryViewStyle
    /// Each library's order in Menu view, by `SourceID.raw`; Server Order without one.
    private(set) var sorts: [String: LibrarySort]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.dictionary(forKey: Self.stylesKey) as? [String: String] ?? [:]
        styles = saved.compactMapValues(LibraryViewStyle.init(rawValue:))
        lastChosen = defaults.string(forKey: Self.lastStyleKey).flatMap(LibraryViewStyle.init(rawValue:))
            ?? Self.defaultStyle
        let savedSorts = defaults.dictionary(forKey: Self.sortsKey) as? [String: String] ?? [:]
        sorts = savedSorts.compactMapValues(LibrarySort.init(rawValue:))
    }

    func sort(for source: SourceID) -> LibrarySort {
        sorts[source.raw] ?? .server
    }

    /// Every folder of `source` lists in `sort` from now on, on this device.
    func setSort(_ sort: LibrarySort, for source: SourceID) {
        guard sorts[source.raw] != sort else { return }
        sorts[source.raw] = sort
        defaults.set(sorts.mapValues(\.rawValue), forKey: Self.sortsKey)
    }

    func style(for source: SourceID) -> LibraryViewStyle {
        styles[source.raw] ?? lastChosen
    }

    /// The user chose `style` in `source`: it is that library's from now on, and the one new libraries start with.
    func set(_ style: LibraryViewStyle, for source: SourceID) {
        guard styles[source.raw] != style || lastChosen != style else { return }
        styles[source.raw] = style
        lastChosen = style
        save()
    }

    /// Libraries seen for the first time take the style chosen last as their own, so a later choice elsewhere
    /// doesn't change them.
    func adopt(_ sources: [SourceID]) {
        let new = sources.filter { styles[$0.raw] == nil }
        guard !new.isEmpty else { return }
        for source in new { styles[source.raw] = lastChosen }
        save()
    }

    private func save() {
        defaults.set(styles.mapValues(\.rawValue), forKey: Self.stylesKey)
        defaults.set(lastChosen.rawValue, forKey: Self.lastStyleKey)
    }
}
