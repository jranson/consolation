//
//  LibraryGridLayout.swift
//  Consolation
//
//  How a library's Grid view sizes its Etagere. Cards sit at the top of their shelf (`cardCrossAlignment = .top`), so
//  an inactive shelf's cards start right under its title, as the active one's do: centered, they sat in the middle
//  of the height every ring keeps for the enlarged card. Each card is as wide as its artwork's shape at the shelf's
//  height (`VideoCard.sizedByArtwork`). On Apple TV the Grid shows three shelves at once, with titles a size smaller
//  than Home's: the Etagere works out the card width from its height and the title height it measures.
//

import EtagereKit
import Foundation

enum LibraryGridLayout {
    /// How many shelves Apple TV's Grid shows at once.
    static let televisionShelves = 3

    /// The Grid's configuration: Settings › Home's choices (alignment, ring or cursor, seam), with the cards at the
    /// top of their shelves, and on Apple TV three shelves to the screen.
    static func configuration(base: EtagereConfiguration, isTelevision: Bool) -> EtagereConfiguration {
        var configuration = base
        configuration.cardCrossAlignment = .top
        if isTelevision {
            configuration.metrics = .fitting(shelves: televisionShelves, base: .fixed(televisionMetrics))
        }
        return configuration
    }

    /// Apple TV's starting metrics with `.callout` titles and less growth and spacing; the fit chooses the card
    /// width. Every ring keeps room for the Active ShelfCard's full growth, so the enlarged card stays inside the
    /// Active Shelf's highlight.
    static var televisionMetrics: EtagereResolvedMetrics {
        var metrics = EtagereResolvedMetrics.starting(.television, containerWidth: 1920)
        metrics.titleStyle = .callout
        metrics.activeScale = 1.12
        metrics.shelfSpacing = 20
        metrics.cardSpacing = 32
        return metrics
    }
}
