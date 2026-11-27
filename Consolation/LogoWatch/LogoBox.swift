//
//  LogoBox.swift
//  Consolation
//
//  The box drawn around a logo by hand, as a share of the picture (0...1, origin top-left): moving it, changing its
//  size and dragging its corners, always inside the picture and never smaller than a logo can be. Pure, so the
//  rules are tested without a view.
//

import CoreGraphics

nonisolated struct LogoBox: Equatable, Sendable {
    enum Direction: Sendable {
        case leftward, rightward, upward, downward

        var vector: CGVector {
            switch self {
            case .leftward: CGVector(dx: -1, dy: 0)
            case .rightward: CGVector(dx: 1, dy: 0)
            case .upward: CGVector(dx: 0, dy: -1)
            case .downward: CGVector(dx: 0, dy: 1)
            }
        }
    }

    /// What the arrows do on Apple TV.
    enum Mode: String, Sendable {
        case move, size
    }

    enum Corner: CaseIterable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    /// Where network logos usually sit: the lower right.
    static let initial = CGRect(x: 0.76, y: 0.70, width: 0.18, height: 0.20)
    static let minimumSide = 0.03
    /// One press of an arrow.
    static let firstStep = 0.004
    static let fastestStep = 0.03

    var rect = LogoBox.initial

    /// Where a small live picture of `size` goes in `container` so that it covers none of `box` (both in the
    /// container's points): a corner, `inset` from the edges. The corners in the box's own half (top or bottom)
    /// come first, the one across from the box before the one beside it, since the hints sit in the other half;
    /// the other half's corners count only in a container wide enough to hold the hints between them. Nil when
    /// the box leaves no corner free. `top` is what the status bar takes of the container.
    static func pipFrame(avoiding box: CGRect, in container: CGSize, size: CGSize, inset: CGFloat,
                         top: CGFloat = 0) -> CGRect? {
        guard container.width >= size.width + 2 * inset, container.height >= size.height + 2 * inset
        else { return nil }
        let isLow = box.midY > container.height / 2
        let isRight = box.midX > container.width / 2
        let highest = max(inset, top + pipGap / 2)
        let near = isLow ? container.height - size.height - inset : highest
        let far = isLow ? highest : container.height - size.height - inset
        let across = isRight ? inset : container.width - size.width - inset
        let beside = isRight ? container.width - size.width - inset : inset
        var corners = [CGPoint(x: across, y: near), CGPoint(x: beside, y: near)]
        if container.width >= pipHintWidth + 2 * (size.width + inset) {
            corners += [CGPoint(x: across, y: far), CGPoint(x: beside, y: far)]
        }
        let reach = box.insetBy(dx: -pipGap, dy: -pipGap)
        return corners.map { CGRect(origin: $0, size: size) }.first { !$0.intersects(reach) }
    }

    /// The least space kept between the box and the live picture.
    static let pipGap: CGFloat = 12
    /// About how wide the hints are.
    static let pipHintWidth: CGFloat = 700

    /// How far an arrow held down moves at its `count`th repeat: slowly at first, for the last few pixels, then
    /// faster the longer it is held.
    static func step(forRepeat count: Int) -> Double {
        min(fastestStep, firstStep * (1 + Double(max(0, count)) / 4))
    }

    mutating func nudge(_ direction: Direction, mode: Mode, by step: Double) {
        let vector = direction.vector
        switch mode {
        case .move: move(by: CGVector(dx: vector.dx * step, dy: vector.dy * step))
        case .size: resize(by: CGVector(dx: vector.dx * step, dy: vector.dy * step))
        }
    }

    /// Apple TV's arrows: the box is steered by its middle, which stays in the picture while the box itself may
    /// hang over the edge. So the cross hairs reach a logo in a corner whatever the box's size, and sizing (about
    /// the middle) never moves them. `inPicture` is the part that counts.
    mutating func steer(_ direction: Direction, mode: Mode, by step: Double) {
        let vector = direction.vector
        var middle = CGPoint(x: rect.midX, y: rect.midY)
        var size = rect.size
        switch mode {
        case .move:
            middle.x = min(max(0, middle.x + vector.dx * step), 1)
            middle.y = min(max(0, middle.y + vector.dy * step), 1)
        case .size:
            size.width = min(max(Self.minimumSide, size.width + vector.dx * step * 2), 1)
            size.height = min(max(Self.minimumSide, size.height + vector.dy * step * 2), 1)
        }
        rect = CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width,
                      height: size.height)
    }

    /// The part of the box inside the picture.
    var inPicture: CGRect {
        rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// Moves the box, stopping at the picture's edges.
    mutating func move(by offset: CGVector) {
        rect.origin.x = min(max(0, rect.minX + offset.dx), 1 - rect.width)
        rect.origin.y = min(max(0, rect.minY + offset.dy), 1 - rect.height)
    }

    /// Right and down grow the box, left and up shrink it, about its middle (so a box at an edge grows inward).
    mutating func resize(by change: CGVector) {
        let width = min(max(Self.minimumSide, rect.width + change.dx * 2), 1)
        let height = min(max(Self.minimumSide, rect.height + change.dy * 2), 1)
        let middle = CGPoint(x: rect.midX, y: rect.midY)
        rect = CGRect(x: min(max(0, middle.x - width / 2), 1 - width),
                      y: min(max(0, middle.y - height / 2), 1 - height), width: width, height: height)
    }

    /// The box between two points (a drag on the bare picture draws a new one).
    mutating func span(from start: CGPoint, to end: CGPoint) {
        let first = Self.clamped(start)
        let second = Self.clamped(end)
        var drawn = CGRect(x: min(first.x, second.x), y: min(first.y, second.y),
                           width: abs(first.x - second.x), height: abs(first.y - second.y))
        drawn.size.width = max(Self.minimumSide, drawn.width)
        drawn.size.height = max(Self.minimumSide, drawn.height)
        drawn.origin.x = min(drawn.minX, 1 - drawn.width)
        drawn.origin.y = min(drawn.minY, 1 - drawn.height)
        rect = drawn
    }

    func point(of corner: Corner) -> CGPoint {
        switch corner {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    /// The corner across from `corner`, which stays put while `corner` is dragged.
    func anchor(for corner: Corner) -> CGPoint {
        switch corner {
        case .topLeft: point(of: .bottomRight)
        case .topRight: point(of: .bottomLeft)
        case .bottomLeft: point(of: .topRight)
        case .bottomRight: point(of: .topLeft)
        }
    }

    /// The corner within `reach` of `point`, nearest first.
    func corner(near point: CGPoint, reach: CGSize) -> Corner? {
        Corner.allCases
            .filter { abs(self.point(of: $0).x - point.x) <= reach.width
                && abs(self.point(of: $0).y - point.y) <= reach.height }
            .min { distance(point, self.point(of: $0)) < distance(point, self.point(of: $1)) }
    }

    private func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
        hypot(first.x - second.x, first.y - second.y)
    }

    private static func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, point.x), 1), y: min(max(0, point.y), 1))
    }
}
