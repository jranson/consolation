//
//  LibraryGridLayoutTests.swift
//  ConsolationTests
//

import EtagereKit
import Foundation
import MediaSourceKit
import Testing
@testable import Consolation

@MainActor
@Suite("Library Grid layout")
struct LibraryGridLayoutTests {
    @Test func appleTVFitsThreeShelvesWithSmallerTitles() {
        let configuration = LibraryGridLayout.configuration(base: EtagereConfiguration(), isTelevision: true)
        #expect(configuration.metrics == .fitting(shelves: 3, base: .fixed(LibraryGridLayout.televisionMetrics)))
        let metrics = LibraryGridLayout.televisionMetrics
        #expect(metrics.titleStyle == .callout)
        #expect(metrics.widthClass == .television)
        // The pane under the collapsed menu's header on a 1080p screen: the fit fills it with three shelves.
        let fitted = configuration.metrics.resolved(containerSize: CGSize(width: 1920, height: 864),
                                                    aspectRatio: VideoCard.faceAspectRatio,
                                                    cardCrossAlignment: .top, isTelevision: true)
        #expect(fitted.cardWidth > 200)
        #expect(fitted.titleStyle == .callout)
    }

    @Test func cardsSitAtTheTopOfTheirShelvesEverywhere() {
        let mac = LibraryGridLayout.configuration(base: EtagereConfiguration(), isTelevision: false)
        #expect(mac.cardCrossAlignment == .top)
        #expect(mac.metrics == .automatic)
        let television = LibraryGridLayout.configuration(base: EtagereConfiguration(), isTelevision: true)
        #expect(television.cardCrossAlignment == .top)
    }

    /// Grid cards take their artwork's shape; Home's keep the shelf's.
    @Test func gridCardsAreSizedByTheirArtwork() throws {
        let art = try #require(URL(string: "https://media.example.com/art/poster.webp"))
        var artwork = Artwork(poster: .remote(art, headerKeys: []))
        artwork.posterAspectRatio = 500.0 / 750.0
        let item = MediaItem(id: MediaItemID(source: SourceID(raw: "bullpen:den"), key: "pub:1"),
                             kind: .movie(year: nil), title: "Coyote", artwork: artwork)
        let home = VideoCard.make(from: item)
        #expect(home.cardAspectRatio == nil)
        #expect(home.sizedByArtwork().cardAspectRatio == CGFloat(500.0 / 750.0))
        let plain = MediaItem(id: MediaItemID(source: SourceID(raw: "bullpen:den"), key: "pub:2"), kind: .file,
                              title: "Clip")
        #expect(VideoCard.make(from: plain).sizedByArtwork().cardAspectRatio == nil)
    }
}
