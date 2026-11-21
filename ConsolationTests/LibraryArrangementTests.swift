//
//  LibraryArrangementTests.swift
//  ConsolationTests
//
//  Menu view's order, quick filters and fast-scroll sections over fixture items, at a fixed date and calendar.
//

import Foundation
import MediaSourceKit
import Testing
@testable import Consolation

@MainActor
struct LibraryArrangementTests {
    private static let source = SourceID(raw: "bullpen:den")
    /// Thursday 2026-11-19, 12:00 UTC.
    private static let now = Date(timeIntervalSince1970: 1_795_089_600)
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        calendar.locale = Locale(identifier: "en_US")
        calendar.firstWeekday = 1
        return calendar
    }

    private static func days(_ count: Double) -> Date { now.addingTimeInterval(-count * 86_400) }

    private static func item(_ key: String, _ title: String, kind: MediaItem.Kind = .file, added: Date? = nil,
                             progress: PlaybackProgress? = nil) -> MediaItem {
        var item = MediaItem(id: MediaItemID(source: source, key: key), kind: kind, title: title)
        item.addedAt = added
        item.progress = progress
        return item
    }

    private static let items: [MediaItem] = [
        item("f", "Series", kind: .folder),
        item("a", "apple", added: days(0.1)),
        item("b", "Banana", added: days(2)),
        item("c", "cherry", added: days(10)),
        item("d", "Date", added: days(60)),
        item("e", "Éclair", added: days(400)),
        item("g", "42 Things"),
        item("r", "Live Game", kind: .recording(airedAt: nil, recordedAt: days(0.2), inProgress: true, channel: nil),
             added: days(30)),
        item("p", "Half Watched", added: days(20),
             progress: PlaybackProgress(position: .seconds(60), duration: .seconds(600), updatedAt: days(1)))
    ]

    private static func sections(_ sort: LibrarySort, _ filter: LibraryFilter = .all) -> [LibrarySection] {
        LibraryArrangement.sections(items, sort: sort, filter: filter, now: now, calendar: calendar)
    }

    @Test func serverOrderIsOneSection() {
        let sections = Self.sections(.server)
        #expect(sections.count == 1)
        #expect(sections[0].items == Self.items)
    }

    @Test func dateAddedGroupsNewestFirst() {
        let sections = Self.sections(.dateAdded)
        #expect(sections.map(\.id) == ["folders", "today", "week", "month", "month-2026-10", "month-2026-9",
                                       "year-2025", "undated"])
        #expect(sections.map(\.indexLabel) == ["▤", "Today", "Week", "Month", "Oct", "Sep", "2025", "–"])
        #expect(sections[1].items.map(\.title) == ["apple"])
        #expect(sections[3].items.map(\.title) == ["cherry"])
        #expect(sections.last?.items.map(\.title) == ["42 Things"])
    }

    @Test func dateAiredUsesTheRecordingDate() {
        let today = Self.sections(.dateAired).first { $0.id == "today" }
        #expect(today?.items.map(\.title) == ["apple", "Live Game"])
    }

    @Test func nameGroupsByLetterIgnoringCaseAndAccents() {
        let sections = Self.sections(.name)
        #expect(sections.map(\.indexLabel) == ["▤", "#", "A", "B", "C", "D", "E", "H", "L"])
        #expect(sections.first { $0.id == "letter-E" }?.items.map(\.title) == ["Éclair"])
    }

    @Test func filtersKeepOnlyWhatMatches() {
        let inProgress = Self.sections(.server, .inProgress).flatMap(\.items).map(\.title)
        #expect(inProgress == ["Live Game", "Half Watched"])
        let recent = Self.sections(.dateAdded, .recentlyAdded).flatMap(\.items).map(\.title)
        #expect(recent == ["apple", "Banana", "cherry"])
        #expect(Self.sections(.name, .recentlyAdded).allSatisfy { $0.id != "folders" })
    }

    /// A server that reports no progress (Bullpen): where playback stopped on this device counts.
    @Test func inProgressUsesTheProgressGiven() {
        let local = PlaybackProgress(position: .seconds(90), duration: .seconds(900), updatedAt: Self.days(1))
        let sections = LibraryArrangement.sections(Self.items, sort: .server, filter: .inProgress, progress: { item in
            item.title == "Banana" ? local : item.progress
        }, now: Self.now, calendar: Self.calendar)
        #expect(sections.flatMap(\.items).map(\.title) == ["Banana", "Live Game", "Half Watched"])
    }

    @Test func theResumeStoreFallsBackToWherePlaybackStopped() {
        let store = ResumeStore(documents: DefaultsDocumentStore(defaults: TestDefaults.make()))
        let banana = Self.items[2]
        #expect(store.progress(of: banana) == nil)
        store.record(banana.id, position: .seconds(120), duration: .seconds(1200))
        #expect(store.progress(of: banana)?.position == .seconds(120))
        let watched = Self.items.last
        #expect(watched.map(store.progress(of:)) == watched?.progress, "the server's progress comes first")
    }
}
