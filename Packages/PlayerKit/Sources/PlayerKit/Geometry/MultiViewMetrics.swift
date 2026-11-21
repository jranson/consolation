//
//  MultiViewMetrics.swift
//  PlayerKit
//
//  Sizes for the grid and the foreground tile.
//

import CoreGraphics

nonisolated public struct MultiViewMetrics: Hashable, Sendable {
    /// Gap between grid cells.
    public var spacing: CGFloat
    /// The gap the grid's height is worked out with, when it differs from `spacing`: the grid keeps the height it has
    /// with this gap, and its cells grow into the narrower gaps (tvOS). Nil sizes the grid with `spacing`.
    public var sizingSpacing: CGFloat?
    /// Margin around the grid.
    public var padding: CGFloat
    /// The foreground frame is the container inset by this fraction of its size on every side...
    public var foregroundInsetFraction: CGFloat
    /// ...but at least this many points.
    public var minimumForegroundInset: CGFloat
    /// The foreground frame's scale beyond that inset frame, still kept `minimumForegroundInset` inside the container.
    public var foregroundScale: CGFloat
    /// Corners of the foreground tile's video layer (continuous).
    public var foregroundCornerRadius: CGFloat
    /// Corners of grid tiles' video layers.
    public var gridCornerRadius: CGFloat
    /// Opacity of the black layer over tiles behind the foreground tile.
    public var dimming: Double
    /// Width of the focus ring on the focused grid tile.
    public var focusRingWidth: CGFloat

    public init(spacing: CGFloat = 16, sizingSpacing: CGFloat? = nil, padding: CGFloat = 16,
                foregroundInsetFraction: CGFloat = 0.05, minimumForegroundInset: CGFloat = 24,
                foregroundScale: CGFloat = 1, foregroundCornerRadius: CGFloat = 18, gridCornerRadius: CGFloat = 12,
                dimming: Double = 0.35, focusRingWidth: CGFloat = 4) {
        self.spacing = spacing
        self.sizingSpacing = sizingSpacing
        self.padding = padding
        self.foregroundInsetFraction = foregroundInsetFraction
        self.minimumForegroundInset = minimumForegroundInset
        self.foregroundScale = foregroundScale
        self.foregroundCornerRadius = foregroundCornerRadius
        self.gridCornerRadius = gridCornerRadius
        self.dimming = dimming
        self.focusRingWidth = focusRingWidth
    }

    /// Starting values per platform (tune on device): roomier on the TV, where the gaps are half the 40 pt the grid
    /// is sized with, so the tiles are bigger in the same height. The tile in front is 5% bigger than the inset frame.
    public static var standard: MultiViewMetrics {
        #if os(tvOS)
        MultiViewMetrics(spacing: 20, sizingSpacing: 40, padding: 60, foregroundScale: 1.05, focusRingWidth: 6)
        #else
        MultiViewMetrics(foregroundScale: 1.05)
        #endif
    }
}

/// Where one tile goes and how it looks, for the current mode.
nonisolated public struct TilePlacement: Hashable, Sendable {
    public var frame: CGRect
    public var zIndex: Double
    /// Behind the foreground tile: a black layer darkens it.
    public var isDimmed: Bool
    public var cornerRadius: CGFloat
    public var isForeground: Bool
    /// Takes focus, clicks and taps (false behind the foreground tile, in the mini player and when hidden).
    public var isInteractive: Bool
    /// Drawn at all (false for the tiles other than the audible one in the mini player).
    public var isVisible: Bool

    public init(frame: CGRect, zIndex: Double = 0, isDimmed: Bool = false, cornerRadius: CGFloat = 0,
                isForeground: Bool = false, isInteractive: Bool = true, isVisible: Bool = true) {
        self.frame = frame
        self.zIndex = zIndex
        self.isDimmed = isDimmed
        self.cornerRadius = cornerRadius
        self.isForeground = isForeground
        self.isInteractive = isInteractive
        self.isVisible = isVisible
    }
}
