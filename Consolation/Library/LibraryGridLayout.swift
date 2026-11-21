//
//  LibraryGridLayout.swift
//  Consolation
//
//  How a library's Grid view sizes its Etagere. Cards sit at the top of their shelf (`cardCrossAlignment = .top`), so
//  an inactive shelf's cards start right under its title, as the active one's do: centered, they sat in the middle
//  of the height every ring keeps for the enlarged card. On Apple TV the Grid shows three shelves at once: the card
//  width is worked out from the Grid's height, and shelf titles are a size smaller than Home's.
//

import EtagereKit
import Foundation
#if os(tvOS)
import UIKit
#endif

enum LibraryGridLayout {
    /// How many shelves Apple TV's Grid shows at once.
    static let televisionShelves = 3
    /// The shelf title's line height (tvOS `.headline`), as the Etagere measures it, so the cards fill the height.
    static var televisionTitleHeight: CGFloat {
        #if os(tvOS)
        UIFont.preferredFont(forTextStyle: .headline).lineHeight.rounded(.up)
        #else
        46
        #endif
    }
    /// The gap the Etagere keeps under a tvOS shelf title (`EtagereLayout.titleSpacing`).
    static let televisionTitleSpacing: CGFloat = 12
    /// The narrowest card the fit may choose, for a short screen.
    static let televisionMinimumCardWidth: CGFloat = 220

    /// The Grid's configuration: Settings › Home's choices (alignment, ring or cursor, seam), with the cards at the
    /// top of their shelves, and on Apple TV, once its size is known, three shelves to the screen.
    static func configuration(base: EtagereConfiguration, size: CGSize?, isTelevision: Bool) -> EtagereConfiguration {
        var configuration = base
        configuration.cardCrossAlignment = .top
        if isTelevision, let size, size.height > 0 {
            configuration.metrics = .fixed(televisionMetrics(height: size.height))
        }
        return configuration
    }

    /// Apple TV's starting metrics with a smaller title, less growth and spacing, and the card width that fits
    /// `televisionShelves` shelves in `height`. One shelf is its title, the gap under it and its ring; every ring
    /// keeps the enlarged card's height, so an idle shelf has `activeScale - 1` of a card's height free under its
    /// cards: a smaller scale and spacing keep the gap between shelves small. Shelves are `shelfSpacing` apart, inside
    /// the Etagere's top and bottom insets.
    static func televisionMetrics(height: CGFloat,
                                  aspectRatio: CGFloat = VideoCard.faceAspectRatio) -> EtagereResolvedMetrics {
        var metrics = EtagereResolvedMetrics.starting(.television, containerWidth: 1920)
        let widest = metrics.cardWidth
        metrics.titleStyle = .headline
        metrics.activeScale = 1.12
        metrics.shelfSpacing = 20
        metrics.cardSpacing = 32
        // The Etagere's inset above the first shelf and below the last (`EtagereLayout.topInset`).
        let inset = (metrics.shelfSpacing * 0.4).rounded() + 4
        let shelves = CGFloat(televisionShelves)
        let shelfHeight = (height - 2 * inset - (shelves - 1) * metrics.shelfSpacing) / shelves
        let ringHeight = shelfHeight - televisionTitleHeight - televisionTitleSpacing
        let fitting = (ringHeight / metrics.activeScale * aspectRatio).rounded(.down)
        metrics.cardWidth = min(max(fitting, televisionMinimumCardWidth), widest)
        return metrics
    }
}
