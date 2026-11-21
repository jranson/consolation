//
//  LibraryGridLayoutTests.swift
//  ConsolationTests
//

import EtagereKit
import Foundation
import Testing
@testable import Consolation

@MainActor
@Suite("Library Grid layout")
struct LibraryGridLayoutTests {
    /// The height three shelves take with `metrics`, inside the Etagere's insets.
    private func heightOfThreeShelves(_ metrics: EtagereResolvedMetrics) -> CGFloat {
        let ring = metrics.reservedRingHeight(aspectRatio: VideoCard.faceAspectRatio)
        let shelf = LibraryGridLayout.televisionTitleHeight + LibraryGridLayout.televisionTitleSpacing + ring
        let inset = (metrics.shelfSpacing * 0.4).rounded() + 4
        return 3 * shelf + 2 * metrics.shelfSpacing + 2 * inset
    }

    @Test func appleTVFitsThreeShelvesWithSmallerTitles() {
        // The pane under the collapsed menu's header on a 1080p screen.
        for height: CGFloat in [820, 864, 900] {
            let metrics = LibraryGridLayout.televisionMetrics(height: height)
            #expect(heightOfThreeShelves(metrics) <= height, "three shelves fit in \(height)")
            #expect(heightOfThreeShelves(metrics) > height - 12, "and fill it")
            #expect(metrics.titleStyle == .headline)
            #expect(metrics.widthClass == .television)
        }
    }

    @Test func cardsStayBetweenTheirLimits() {
        let tall = LibraryGridLayout.televisionMetrics(height: 4000)
        #expect(tall.cardWidth == EtagereResolvedMetrics.starting(.television, containerWidth: 1920).cardWidth)
        let short = LibraryGridLayout.televisionMetrics(height: 300)
        #expect(short.cardWidth == LibraryGridLayout.televisionMinimumCardWidth)
    }

    @Test func cardsSitAtTheTopOfTheirShelvesEverywhere() {
        let mac = LibraryGridLayout.configuration(base: EtagereConfiguration(), size: CGSize(width: 1200, height: 800),
                                                  isTelevision: false)
        #expect(mac.cardCrossAlignment == .top)
        #expect(mac.metrics == .automatic)
        let television = LibraryGridLayout.configuration(base: EtagereConfiguration(),
                                                         size: CGSize(width: 1920, height: 864), isTelevision: true)
        #expect(television.cardCrossAlignment == .top)
        #expect(television.metrics == .fixed(LibraryGridLayout.televisionMetrics(height: 864)))
        // Before the Grid's size is known, Apple TV keeps the starting metrics.
        let unsized = LibraryGridLayout.configuration(base: EtagereConfiguration(), size: nil, isTelevision: true)
        #expect(unsized.metrics == .automatic)
    }
}
