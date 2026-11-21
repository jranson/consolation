//
//  LibraryGridShelvesTests.swift
//  ConsolationTests
//
//  Grid view's shelves under a sort and a filter: the folder's own videos split into a shelf per section, and each
//  subfolder's shelf filtered and sorted, with See All when it holds more than it shows.
//

import EtagereKit
import Foundation
import MediaSourceKit
import Testing
@testable import Consolation

@MainActor
struct LibraryGridShelvesTests {
    private static let source = SourceID(raw: "bullpen:den")
    private static let location = LibraryLocation(source: source, parent: nil, title: "Den")

    private static func item(_ key: String, _ title: String, kind: MediaItem.Kind = .file,
                             progress: PlaybackProgress? = nil) -> MediaItem {
        var item = MediaItem(id: MediaItemID(source: source, key: key), kind: kind, title: title)
        item.progress = progress
        return item
    }

    private static let started = PlaybackProgress(position: .seconds(60), duration: .seconds(600), updatedAt: .now)
    private static let videos = [item("b", "Banana"), item("a", "apple"), item("a2", "Avocado", progress: started)]
    private static let folder = item("f", "Recordings", kind: .folder)

    private static func shelves(sort: LibrarySort = .server, filter: LibraryFilter = .all,
                                contents: [MediaItemID: Page<MediaItem>?] = [:]) -> LibraryGridShelves {
        LibraryGridShelves(location: location, videos: videos, folders: [folder], contents: contents, sort: sort,
                           filter: filter)
    }

    @Test func serverOrderKeepsOneVideosShelf() {
        let built = Self.shelves()
        #expect(built.shelves.map(\.id) == [LibraryGridShelves.videosShelfID, Self.folder.cardID])
        #expect(built.shelves[0].title == "Den")
        #expect(built.shelves[0].cards.map(\.title) == ["Banana", "apple", "Avocado"])
        #expect(built.hasVideos)
    }

    @Test func sortedByNameTheVideosSplitIntoLetterShelves() {
        let built = Self.shelves(sort: .name)
        #expect(built.shelves.map(\.title) == ["A", "B", "Recordings"])
        #expect(built.shelves[0].cards.map(\.title) == ["apple", "Avocado"])
    }

    @Test func aFilterWithNoMatchesLeavesAnEmptyShelfThatSaysSo() {
        let built = LibraryGridShelves(location: Self.location, videos: [Self.item("x", "Unwatched")], folders: [],
                                       contents: [:], filter: .inProgress)
        #expect(built.shelves.count == 1)
        #expect(built.shelves[0].cards.isEmpty)
        #expect(built.shelves[0].emptyMessage == "Nothing matches this filter.")
    }

    @Test func aSubfolderShelfIsFilteredAndSorted() {
        let page = Page(items: [Self.item("z", "Zebra", progress: Self.started), Self.item("m", "Moose"),
                                Self.item("k", "Kudu", progress: Self.started)])
        let built = Self.shelves(sort: .name, filter: .inProgress, contents: [Self.folder.id: page])
        #expect(built.shelves.last?.cards.map(\.title) == ["Kudu", "Zebra"])
    }

    @Test func seeAllFollowsTheShelfLimitOrAFurtherPage() {
        let many = (0..<(LibraryGridShelves.shelfLimit + 5)).map { Self.item("v\($0)", "Video \($0)") }
        let full = Self.shelves(contents: [Self.folder.id: Page(items: many)])
        #expect(full.shelves.last?.cards.count == LibraryGridShelves.shelfLimit + 1)
        #expect(full.shelves.last?.cards.last?.title == "See All")
        let partial = Self.shelves(contents: [Self.folder.id: Page(items: [Self.item("v", "Video")],
                                                                  next: PageRequest(offset: 1, limit: 40))])
        #expect(partial.shelves.last?.cards.map(\.title) == ["Video", "See All"])
    }

    @Test func anUnreadSubfolderSaysSo() {
        let built = Self.shelves()
        #expect(built.shelves.last?.emptyMessage == "Couldn't read this from the server.")
    }

    @Test func onlyFoldersMeansNoFilters() {
        let built = LibraryGridShelves(location: Self.location, videos: [], folders: [Self.folder],
                                       contents: [Self.folder.id: Page(items: [Self.item("s", "Show", kind: .folder)])])
        #expect(!built.hasVideos)
    }
}
