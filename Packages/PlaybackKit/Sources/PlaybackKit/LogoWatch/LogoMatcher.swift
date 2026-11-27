//
//  LogoMatcher.swift
//  PlaybackKit
//
//  Scores a picture against a `LogoTemplate`: the share of the template's edges the picture has, against the edge
//  density of the rest of the box. The contrast is how many of the logo's edges show beyond those the background
//  would give by itself, so a busy background (a crowd) doesn't hide a logo with firm edges; a missing logo scores
//  about 0 over anything. Where the background is busy enough to drown a faint logo, a low score says nothing
//  (`Reading.isBusy`). A few thousand comparisons per sample: microseconds.
//

import CoreGraphics
import Foundation

nonisolated public enum LogoMatcher {
    /// What one picture says about a logo.
    public struct Reading: Sendable, Equatable {
        /// The share of the template's edges the picture has.
        public var matched: Double
        /// The share of the rest of the box that is edges: how busy the picture is there.
        public var background: Double

        public init(matched: Double = 0, background: Double = 0) {
            self.matched = matched
            self.background = background
        }

        /// The share of the logo's edges that show, of those the background wouldn't give anyway. About 0 when
        /// the logo is gone, well above the template's threshold when it shows; 0 as well where nearly all of
        /// the background is edges, which leaves too little to tell by.
        public var contrast: Double {
            let room = 1 - background
            guard room >= Self.leastRoom else { return 0 }
            return (matched - background) / room
        }

        /// The background has so many edges of its own that a translucent logo's may be lost among them: a low
        /// contrast then doesn't mean the logo is gone.
        public var isBusy: Bool { background >= Self.busyBackground }

        static let busyBackground = 0.4
        static let leastRoom = 0.15
    }

    /// The contrast of `patch` (see `reading`).
    public static func contrast(of patch: LumaPatch, frameSize: CGSize, template: LogoTemplate) -> Double {
        reading(of: patch, frameSize: frameSize, template: template).contrast
    }

    /// Reads `patch` (one field of luma covering the template's box, with a margin of at least `EdgeMap.radius`
    /// field rows and pixels) from a frame of `frameSize` pixels.
    public static func reading(of patch: LumaPatch, frameSize: CGSize, template: LogoTemplate) -> Reading {
        let learned = template.learnedFrameSize
        guard learned.width > 0, learned.height > 0, patch.bytes.count >= patch.width * patch.height
        else { return Reading() }
        let scaleX = Double(frameSize.width / learned.width)
        let scaleY = Double(frameSize.height / learned.height)
        let (minX, minY) = (Double(template.rect.minX), Double(template.rect.minY))
        let (patchX, patchRow) = (Int(patch.rect.minX), Int(patch.rect.minY) / 2)
        var tally = Tally()
        patch.bytes.withUnsafeBytes { luma in
            for row in 0..<template.maskRows {
                let line = Int((minY + Double(2 * row)) * scaleY) / 2 - patchRow
                for column in 0..<template.maskWidth {
                    let position = Int((minX + Double(column)) * scaleX) - patchX
                    let index = row * template.maskWidth + column
                    let edges = Self.edges(luma, at: position, line, width: patch.width, height: patch.height)
                    tally.add(edges.across, isMask: LogoTemplate.isSet(template.horizontalMask, index))
                    tally.add(edges.down, isMask: LogoTemplate.isSet(template.verticalMask, index))
                }
            }
        }
        return tally.reading
    }

    private struct Tally {
        var mask = 0
        var matched = 0
        var other = 0
        var otherEdges = 0

        mutating func add(_ isEdge: Bool, isMask: Bool) {
            if isMask {
                mask += 1
                if isEdge { matched += 1 }
            } else {
                other += 1
                if isEdge { otherEdges += 1 }
            }
        }

        var reading: Reading {
            guard mask > 0 else { return Reading() }
            return Reading(matched: Double(matched) / Double(mask),
                           background: other > 0 ? Double(otherEdges) / Double(other) : 0)
        }
    }

    private struct Edges {
        var across = false
        var down = false
    }

    /// The edge bits at one pixel of the patch; none where a neighbour falls outside it.
    private static func edges(_ luma: UnsafeRawBufferPointer, at column: Int, _ row: Int, width: Int,
                              height: Int) -> Edges {
        guard column >= 0, column < width, row >= 0, row < height else { return Edges() }
        let radius = EdgeMap.radius
        let index = row * width + column
        var edges = Edges()
        if column >= radius, column < width - radius {
            edges.across = abs(Int(luma[index - radius]) - Int(luma[index + radius])) >= EdgeMap.level
        }
        if row >= radius, row < height - radius {
            let reach = radius * width
            edges.down = abs(Int(luma[index - reach]) - Int(luma[index + reach])) >= EdgeMap.level
        }
        return edges
    }
}
