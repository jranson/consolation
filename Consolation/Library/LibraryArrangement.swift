//
//  LibraryArrangement.swift
//  Consolation
//
//  How a folder in Menu view is ordered and grouped: the server's order, newest added, newest recorded or aired, or
//  by name; quick filters (In Progress, Recently Added); and the sections the fast-scroll index jumps between (Today,
//  This Week, This Month, then each earlier month and year, or A–Z). Pure, so it is unit tested.
//

import Foundation
import MediaSourceKit

/// A folder's order in Menu view, kept per library (`LibraryViewPreferences`).
nonisolated enum LibrarySort: String, CaseIterable, Identifiable, Sendable {
    /// As the server lists it, in one section.
    case server
    /// Newest added first, in date sections.
    case dateAdded
    /// Newest recorded or aired first, in date sections.
    case dateAired
    /// A–Z, in letter sections.
    case name

    var id: String { rawValue }

    var label: LocalizedStringResource {
        switch self {
        case .server: "Server Order"
        case .dateAdded: "Date Added"
        case .dateAired: "Date Recorded or Aired"
        case .name: "Name"
        }
    }

    var systemImage: String {
        switch self {
        case .server: "list.bullet"
        case .dateAdded: "calendar.badge.plus"
        case .dateAired: "calendar"
        case .name: "textformat"
        }
    }
}

/// The quick filters above a folder's list.
nonisolated enum LibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    /// Started and not finished (by the server, or where playback stopped on this device), or still recording.
    case inProgress
    /// Added in the last `recentDays` days.
    case recentlyAdded

    var id: String { rawValue }

    var label: LocalizedStringResource {
        switch self {
        case .all: "All"
        case .inProgress: "In Progress"
        case .recentlyAdded: "Recently Added"
        }
    }

    static let recentDays = 14
}

/// One group of a folder's list, and its short name in the fast-scroll index.
nonisolated struct LibrarySection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let indexLabel: String
    var items: [MediaItem]
}

enum LibraryArrangement {
    /// The sections of `items` filtered by `filter` and ordered by `sort`. Folders come first in their own section;
    /// items without the sort's date come last. `progress` is how far each item was watched: the server's, or where
    /// it stopped on this device (`ResumeStore`).
    static func sections(_ items: [MediaItem], sort: LibrarySort, filter: LibraryFilter = .all,
                         progress: (MediaItem) -> PlaybackProgress? = \.progress, now: Date = .now,
                         calendar: Calendar = .current) -> [LibrarySection] {
        let kept = items.filter { matches($0, filter, progress: progress($0), now: now, calendar: calendar) }
        guard sort != .server else {
            return kept.isEmpty ? [] : [LibrarySection(id: "all", title: "", indexLabel: "", items: kept)]
        }
        let folders = kept.filter(\.opensInPlace)
        let videos = kept.filter { !$0.opensInPlace }
        var sections: [LibrarySection] = []
        if !folders.isEmpty {
            sections.append(LibrarySection(id: "folders", title: String(localized: "Folders"), indexLabel: "▤",
                                           items: folders.sorted(by: byName)))
        }
        switch sort {
        case .name: sections += letterSections(videos)
        case .dateAdded, .dateAired: sections += dateSections(videos, sort: sort, now: now, calendar: calendar)
        case .server: break
        }
        return sections
    }

    /// The date `sort` orders an item by: when it was added, or when it was recorded or aired (falling back to added).
    static func date(of item: MediaItem, for sort: LibrarySort) -> Date? {
        switch sort {
        case .dateAdded: return item.addedAt
        case .dateAired:
            switch item.kind {
            case let .recording(airedAt, recordedAt, _, _): return recordedAt ?? airedAt ?? item.addedAt
            case let .episode(_, _, _, airDate): return airDate ?? item.addedAt
            default: return item.addedAt
            }
        case .server, .name: return nil
        }
    }

    static func matches(_ item: MediaItem, _ filter: LibraryFilter, progress: PlaybackProgress?, now: Date = .now,
                        calendar: Calendar = .current) -> Bool {
        switch filter {
        case .all:
            return true
        case .inProgress:
            if case .recording(_, _, true, _) = item.kind { return true }
            guard let progress, !progress.isFinished else { return false }
            return progress.position > .zero
        case .recentlyAdded:
            guard let added = item.addedAt,
                  let cutoff = calendar.date(byAdding: .day, value: -LibraryFilter.recentDays, to: now) else {
                return false
            }
            return added >= cutoff
        }
    }

    private static func byName(_ lhs: MediaItem, _ rhs: MediaItem) -> Bool {
        lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }

    /// A–Z by each title's first letter; titles starting with anything else go under "#", first.
    private static func letterSections(_ items: [MediaItem]) -> [LibrarySection] {
        var groups: [String: [MediaItem]] = [:]
        for item in items {
            let first = item.title.trimmingCharacters(in: .whitespaces).prefix(1)
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased()
            let letter = first.count == 1 && first.first?.isLetter == true ? first : "#"
            groups[letter, default: []].append(item)
        }
        return groups.keys.sorted { lhs, rhs in
            lhs == "#" || (rhs != "#" && lhs < rhs)
        }.map { letter in
            LibrarySection(id: "letter-\(letter)", title: letter, indexLabel: letter,
                           items: groups[letter, default: []].sorted(by: byName))
        }
    }

    /// Newest first: Today, This Week, This Month, then each earlier month of this year and each earlier year, and
    /// No Date last.
    private static func dateSections(_ items: [MediaItem], sort: LibrarySort, now: Date,
                                     calendar: Calendar) -> [LibrarySection] {
        let dated = items.map { (item: $0, date: date(of: $0, for: sort)) }
        let ordered = dated.filter { $0.date != nil }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        var sections: [LibrarySection] = []
        for entry in ordered {
            guard let date = entry.date else { continue }
            let period = DatePeriod(date, now: now, calendar: calendar)
            if sections.last?.id == period.id {
                sections[sections.count - 1].items.append(entry.item)
            } else {
                sections.append(LibrarySection(id: period.id, title: period.title, indexLabel: period.indexLabel,
                                               items: [entry.item]))
            }
        }
        let undated = dated.filter { $0.date == nil }.map(\.item)
        if !undated.isEmpty {
            sections.append(LibrarySection(id: "undated", title: String(localized: "No Date"), indexLabel: "–",
                                           items: undated.sorted(by: byName)))
        }
        return sections
    }
}

/// The date section an item falls in, relative to now.
private nonisolated struct DatePeriod {
    let id: String
    let title: String
    let indexLabel: String

    init(_ date: Date, now: Date, calendar: Calendar) {
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        if calendar.isDate(date, inSameDayAs: now) || date > now {
            self.init(id: "today", title: String(localized: "Today"), indexLabel: String(localized: "Today"))
        } else if calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear) {
            self.init(id: "week", title: String(localized: "This Week"), indexLabel: String(localized: "Week"))
        } else if calendar.isDate(date, equalTo: now, toGranularity: .month) {
            self.init(id: "month", title: String(localized: "This Month"), indexLabel: String(localized: "Month"))
        } else if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            let symbols = calendar.standaloneMonthSymbols
            let short = calendar.shortStandaloneMonthSymbols
            self.init(id: "month-\(year)-\(month)", title: symbols[month - 1], indexLabel: short[month - 1])
        } else {
            self.init(id: "year-\(year)", title: String(year), indexLabel: String(year))
        }
    }

    private init(id: String, title: String, indexLabel: String) {
        self.id = id
        self.title = title
        self.indexLabel = indexLabel
    }
}
