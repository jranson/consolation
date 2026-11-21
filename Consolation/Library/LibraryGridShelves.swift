//
//  LibraryGridShelves.swift
//  Consolation
//
//  The shelves of one folder in Grid view, and what each card stands for. The folder's own videos and channels come
//  first: one shelf in the server's order, or, sorted by date or name, a shelf for each section (Today, This Week…,
//  or A–Z), since the shelves stand in for Menu view's sections and index. Each subfolder's shelf follows, filtered
//  and sorted the same way, with a See All card when it holds more than it shows.
//

import EtagereKit
import Foundation
import MediaSourceKit

struct LibraryGridShelves {
    /// How many entries a folder's shelf shows before its See All card.
    static let shelfLimit = 40
    static let videosShelfID = "library.videos"

    private(set) var shelves: [VideoShelf] = []
    private(set) var items: [VideoCard.ID: MediaItem] = [:]
    /// Whether the folder or any subfolder's shelf holds a video or channel: the filters and sort apply.
    let hasVideos: Bool

    /// - Parameters:
    ///   - videos: the folder's own videos and channels, the first shelf (or shelves, when sorted).
    ///   - folders: its subfolders, a shelf each, in the server's order.
    ///   - contents: each subfolder's entries; nil (or missing) when it couldn't be read. A page with a next page
    ///     has more on the server.
    ///   - progress: how far each item was watched, for In Progress (`LibraryArrangement.sections`).
    init(location: LibraryLocation, videos: [MediaItem], folders: [MediaItem],
         contents: [MediaItemID: Page<MediaItem>?], sort: LibrarySort = .server, filter: LibraryFilter = .all,
         progress: (MediaItem) -> PlaybackProgress? = \.progress) {
        hasVideos = !videos.isEmpty || contents.values.contains { page in
            page?.items.contains { !$0.opensInPlace } == true
        }
        let noMatch = String(localized: "Nothing matches this filter.")
        if !videos.isEmpty {
            let sections = LibraryArrangement.sections(videos, sort: sort, filter: filter, progress: progress)
            if sections.isEmpty {
                shelves.append(VideoShelf(id: Self.videosShelfID, title: location.title, cards: [],
                                          emptyMessage: noMatch))
            } else if sort == .server {
                shelves.append(VideoShelf(id: Self.videosShelfID, title: location.title,
                                          cards: cards(for: sections.flatMap(\.items))))
            } else {
                for section in sections {
                    shelves.append(VideoShelf(id: "\(Self.videosShelfID).\(section.id)", title: section.title,
                                              cards: cards(for: section.items)))
                }
            }
        }
        for folder in folders {
            let page = contents[folder.id].flatMap(\.self)
            let entries = page.map {
                LibraryArrangement.sections($0.items, sort: sort, filter: filter, progress: progress)
            }?.flatMap(\.items) ?? []
            var cards = cards(for: Array(entries.prefix(Self.shelfLimit)))
            if page?.next != nil || entries.count > Self.shelfLimit {
                cards.append(seeAllCard(for: folder))
            }
            let empty = if page == nil {
                String(localized: "Couldn't read this from the server.")
            } else if page?.items.isEmpty == false {
                noMatch
            } else {
                String(localized: "Nothing here yet.")
            }
            shelves.append(VideoShelf(id: folder.cardID, title: folder.title, cards: cards, emptyMessage: empty))
        }
    }

    /// The folder itself, as its shelf's last card: it opens the folder with everything in it.
    private mutating func seeAllCard(for folder: MediaItem) -> VideoCard {
        var seeAll = folder
        seeAll.title = String(localized: "See All")
        seeAll.subtitle = folder.title
        let card = VideoCard.make(from: seeAll)
        items[card.id] = folder
        return card
    }

    private mutating func cards(for entries: [MediaItem]) -> [VideoCard] {
        var seen = Set<VideoCard.ID>()
        return entries.compactMap { item in
            let card = VideoCard.make(from: item).sizedByArtwork()
            // A shelf never repeats a card.
            guard seen.insert(card.id).inserted else { return nil }
            items[card.id] = item
            return card
        }
    }
}

/// What Grid view has read of a folder: its own videos and channels, its subfolders and each one's entries.
struct LibraryGridContents {
    var videos: [MediaItem]
    var folders: [MediaItem]
    var pages: [MediaItemID: Page<MediaItem>?]
    /// Every page was read, of the folder and of each subfolder: sorting and filtering see everything.
    var isComplete: Bool

    /// Reads the folder at `parent` and its subfolders' entries side by side. `complete` reads every page;
    /// otherwise the folder's first page and each subfolder's first shelf's worth.
    static func read(_ parent: MediaItemID?, in source: any LibraryServerSource,
                     complete: Bool) async throws -> LibraryGridContents {
        let children = complete ? try await allChildren(of: parent, in: source)
            : try await source.children(of: parent, page: PageRequest(limit: LibraryFolderView.pageSize))
        let folders = children.items.filter(\.opensInPlace)
        let pages = await withTaskGroup(of: (MediaItemID, Page<MediaItem>?).self) { group in
            for folder in folders {
                group.addTask {
                    let page = complete ? try? await allChildren(of: folder.id, in: source)
                        : try? await source.children(of: folder.id,
                                                     page: PageRequest(limit: LibraryGridShelves.shelfLimit))
                    return (folder.id, page)
                }
            }
            var pages: [MediaItemID: Page<MediaItem>?] = [:]
            for await (id, page) in group { pages[id] = page }
            return pages
        }
        // A read cut short by a new sort or filter is dropped, not kept with its subfolders unread.
        try Task.checkCancellation()
        return LibraryGridContents(videos: children.items.filter { !$0.opensInPlace }, folders: folders,
                                   pages: pages, isComplete: complete)
    }

    /// Every entry of `parent`, page by page, as one page with no next.
    private static func allChildren(of parent: MediaItemID?,
                                    in source: any LibraryServerSource) async throws -> Page<MediaItem> {
        var request: PageRequest? = PageRequest(limit: LibraryFolderView.pageSize)
        var items: [MediaItem] = []
        var seen = Set<MediaItemID>()
        while let current = request {
            try Task.checkCancellation()
            let page = try await source.children(of: parent, page: current)
            items += page.items.filter { seen.insert($0.id).inserted }
            request = page.items.isEmpty ? nil : page.next
        }
        return Page(items: items)
    }
}
