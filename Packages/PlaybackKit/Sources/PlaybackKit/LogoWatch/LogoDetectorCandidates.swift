//
//  LogoDetectorCandidates.swift
//  PlaybackKit
//
//  From steady edges to logos: the picture is cut into cells, cells with enough steady edges are grouped with their
//  neighbours, and each group that has a logo's shape becomes a template, learned from the pictures kept. Lines
//  (the edge of a letterbox bar), anything too small, too large or too wide, and anything that doesn't score against
//  the kept pictures are left out. A group whose surroundings never changed (a still picture, not something drawn
//  over a moving one) ranks low.
//

import CoreGraphics
import Foundation

nonisolated extension LogoDetector {
    /// A cell of the picture, in pixels and field rows.
    static let cellWidth = 16
    static let cellRows = 8
    /// A cell is part of a logo when this share of it is steady edges.
    static let cellShare = 0.1
    /// Pixels (and half as many field rows) added around a group.
    static let padding = 4

    /// The logos found, best first. Empty until pictures are in, and when nothing steady is on screen.
    public func candidates() -> [LogoCandidate] {
        guard sampleCount > 0, width >= Self.cellWidth, height >= Self.cellRows else { return [] }
        let wanted = UInt16(clamping: steadyCount)
        let found = groups(wanted: wanted).compactMap { candidate(in: $0, wanted: wanted) }
            .sorted { $0.score > $1.score }
        // Scraps (a corner of a score box, a word of a caption) score a small part of what a logo does.
        let least = (found.first?.score ?? 0) * Self.leastScoreShare
        return Array(found.prefix { $0.score >= least }.prefix(settings.maximumCandidates))
    }

    struct Cells {
        var columns: Int
        var rows: Int
        var isActive: [Bool]
    }

    /// A box in pixels across and field rows down.
    struct Box: Equatable {
        var minX: Int
        var maxX: Int
        var minRow: Int
        var maxRow: Int
    }

    private func isSteady(_ index: Int, _ wanted: UInt16) -> Bool {
        across[index] >= wanted || down[index] >= wanted
    }

    func cells(wanted: UInt16) -> Cells {
        let columns = width / Self.cellWidth
        let rows = height / Self.cellRows
        let needed = Int(Self.cellShare * Double(Self.cellWidth * Self.cellRows))
        var active = [Bool](repeating: false, count: columns * rows)
        for cellRow in 0..<rows {
            for cellColumn in 0..<columns {
                var steady = 0
                for row in (cellRow * Self.cellRows)..<((cellRow + 1) * Self.cellRows) {
                    let start = row * width + cellColumn * Self.cellWidth
                    for index in start..<(start + Self.cellWidth) where isSteady(index, wanted) { steady += 1 }
                }
                active[cellRow * columns + cellColumn] = steady >= needed
            }
        }
        return Cells(columns: columns, rows: rows, isActive: active)
    }

    /// Groups of active cells (neighbours up to two cells apart sideways, so the letters of a word stay together),
    /// as boxes of cells with a logo's shape. A group too wide for one is searched for a taller part.
    private func groups(wanted: UInt16) -> [Box] {
        let cells = cells(wanted: wanted)
        var seen = [Bool](repeating: false, count: cells.isActive.count)
        var boxes: [Box] = []
        for start in cells.isActive.indices where cells.isActive[start] && !seen[start] {
            let members = Self.group(from: start, in: cells, seen: &seen)
            let columns = members.map { $0 % cells.columns }
            let rows = members.map { $0 / cells.columns }
            let box = Box(minX: columns.min() ?? 0, maxX: columns.max() ?? 0, minRow: rows.min() ?? 0,
                          maxRow: rows.max() ?? 0)
            if Self.hasLogoShape(box, columns: cells.columns, rows: cells.rows) {
                boxes.append(box)
            } else {
                boxes += Self.tallParts(of: members, columns: cells.columns).filter {
                    Self.hasLogoShape($0, columns: cells.columns, rows: cells.rows)
                }
            }
        }
        return boxes
    }

    /// The active cells connected to `start`.
    private static func group(from start: Int, in cells: Cells, seen: inout [Bool]) -> [Int] {
        var members: [Int] = []
        var queue = [start]
        seen[start] = true
        while let cell = queue.popLast() {
            members.append(cell)
            let (column, row) = (cell % cells.columns, cell / cells.columns)
            for nextRow in max(0, row - 1)...min(cells.rows - 1, row + 1) {
                for nextColumn in max(0, column - 2)...min(cells.columns - 1, column + 2) {
                    let next = nextRow * cells.columns + nextColumn
                    guard cells.isActive[next], !seen[next] else { continue }
                    seen[next] = true
                    queue.append(next)
                }
            }
        }
        return members
    }

    /// A logo standing against a banner (a news program's lower third, which stays for a whole story) is one wide
    /// group with it. The logo is usually the taller of the two: the runs of columns with more active cells than
    /// the group's median column, each with the rows its columns span.
    static func tallParts(of members: [Int], columns: Int) -> [Box] {
        struct Span {
            var count = 0
            var rows: ClosedRange<Int>
        }
        var spans: [Int: Span] = [:]
        for cell in members {
            let (column, row) = (cell % columns, cell / columns)
            var span = spans[column] ?? Span(rows: row...row)
            span.count += 1
            span.rows = min(span.rows.lowerBound, row)...max(span.rows.upperBound, row)
            spans[column] = span
        }
        let counts = spans.values.map(\.count).sorted()
        guard !counts.isEmpty else { return [] }
        let median = counts[counts.count / 2]
        var parts: [Box] = []
        for column in spans.keys.sorted() {
            guard let span = spans[column], span.count > median else { continue }
            if let last = parts.last, last.maxX == column - 1 {
                parts[parts.count - 1] = Box(minX: last.minX, maxX: column,
                                             minRow: min(last.minRow, span.rows.lowerBound),
                                             maxRow: max(last.maxRow, span.rows.upperBound))
            } else {
                parts.append(Box(minX: column, maxX: column, minRow: span.rows.lowerBound,
                                 maxRow: span.rows.upperBound))
            }
        }
        return parts
    }

    /// Not a line, and not a large part of the picture.
    static func hasLogoShape(_ cells: Box, columns: Int, rows: Int) -> Bool {
        let across = cells.maxX - cells.minX + 1
        let down = cells.maxRow - cells.minRow + 1
        if min(across, down) <= 1, max(across, down) >= 6 { return false }
        return Double(across) <= 0.5 * Double(columns) && Double(down) <= 0.4 * Double(rows)
    }

    /// The steady pixels of a group of cells, tightened and padded; nil when there are too few.
    private func pixelBox(of cells: Box, wanted: UInt16) -> Box? {
        tightened(Box(minX: cells.minX * Self.cellWidth, maxX: (cells.maxX + 1) * Self.cellWidth - 1,
                      minRow: cells.minRow * Self.cellRows, maxRow: (cells.maxRow + 1) * Self.cellRows - 1),
                  wanted: wanted, minimumEdges: Self.minimumEdges)
    }

    /// The steady pixels inside a box of pixels and field rows, tightened and padded; nil when there are too few.
    private func tightened(_ outer: Box, wanted: UInt16, minimumEdges: Int) -> Box? {
        var box: Box?
        var count = 0
        for row in outer.minRow...outer.maxRow {
            for column in outer.minX...outer.maxX where isSteady(row * width + column, wanted) {
                count += 1
                box = box.map {
                    Box(minX: min($0.minX, column), maxX: max($0.maxX, column), minRow: min($0.minRow, row),
                        maxRow: max($0.maxRow, row))
                } ?? Box(minX: column, maxX: column, minRow: row, maxRow: row)
            }
        }
        guard var box, count >= minimumEdges else { return nil }
        box = Box(minX: max(0, box.minX - Self.padding), maxX: min(width - 1, box.maxX + Self.padding),
                  minRow: max(0, box.minRow - Self.padding / 2),
                  maxRow: min(height - 1, box.maxRow + Self.padding / 2))
        guard box.maxX - box.minX + 1 >= Self.minimumWidth, box.maxRow - box.minRow + 1 >= Self.minimumRows
        else { return nil }
        return box
    }

    /// The logo inside a box the user drew (`region` is 0...1 of the picture): whatever stayed in place there, with
    /// none of the detector's own doubts about shape or rank. Nil when too little in the box held still, or when
    /// it doesn't score against the pictures kept.
    public func candidate(in region: CGRect) -> LogoCandidate? {
        guard sampleCount > 0, width > 0, height > 0 else { return nil }
        let area = region.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !area.isEmpty else { return nil }
        let outer = Box(minX: min(width - 1, Int(area.minX * CGFloat(width))),
                        maxX: min(width - 1, Int((area.maxX * CGFloat(width)).rounded(.up))),
                        minRow: min(height - 1, Int(area.minY * CGFloat(height))),
                        maxRow: min(height - 1, Int((area.maxY * CGFloat(height)).rounded(.up))))
        let wanted = UInt16(clamping: steadyCount)
        guard let box = tightened(outer, wanted: wanted, minimumEdges: Self.minimumDrawnEdges) else { return nil }
        return candidate(box: box, wanted: wanted)
    }

    /// A box the user drew needs fewer steady edges than one the detector proposes itself.
    static let minimumDrawnEdges = 40
    static let minimumEdges = 200
    /// A candidate must score at least this share of the best one's score.
    static let leastScoreShare = 0.3
    static let minimumWidth = 24
    static let minimumRows = 8
    /// A template must score at least this against the pictures kept.
    static let minimumContrast = 0.2

    private func candidate(in cells: Box, wanted: UInt16) -> LogoCandidate? {
        pixelBox(of: cells, wanted: wanted).flatMap { candidate(box: $0, wanted: wanted) }
    }

    private func candidate(box: Box, wanted: UInt16) -> LogoCandidate? {
        let columns = box.maxX - box.minX + 1
        let rows = box.maxRow - box.minRow + 1
        var horizontal = [UInt8](repeating: 0, count: columns * rows)
        var vertical = [UInt8](repeating: 0, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let index = (box.minRow + row) * width + box.minX + column
                if across[index] >= wanted { horizontal[row * columns + column] = 1 }
                if down[index] >= wanted { vertical[row * columns + column] = 1 }
            }
        }
        let rect = CGRect(x: box.minX, y: box.minRow * 2, width: columns, height: rows * 2)
        var template = LogoTemplate(rect: rect, learnedFrameSize: frameSize, horizontal: horizontal,
                                    vertical: vertical)
        // Scored with the margin a watch will have.
        let margin = LumaCopier.pixelRect(template.region, width: width, height: height * 2, margin: Self.padding)
        let pictures = recent.compactMap { $0.cropped(to: margin) }
        let contrasts = pictures.map { LogoMatcher.contrast(of: $0, frameSize: frameSize, template: template) }
        guard let best = contrasts.indices.max(by: { contrasts[$0] < contrasts[$1] }) else { return nil }
        let median = contrasts.sorted()[contrasts.count / 2]
        guard median >= Self.minimumContrast else { return nil }
        template.learnedMedianContrast = median
        let isSteadyAt = zip(horizontal, vertical).map { $0 != 0 || $1 != 0 }
        let change = Self.change(in: recent.compactMap { $0.cropped(to: rect) }, except: isSteadyAt)
        let score = median * Double(template.edgeCount).squareRoot() * (change >= Self.livelyChange ? 1 : 0.35)
            * (Self.isInCorner(rect, of: frameSize) ? 1.5 : 1)
        return LogoCandidate(template: template, preview: pictures[best], score: score)
    }

    /// The surroundings of something drawn over a moving picture change by at least this much (luma levels).
    static let livelyChange = 1.5

    /// The mean luma change between consecutive pictures, at the pixels that aren't steady edges.
    static func change(in pictures: [LumaPatch], except isSteady: [Bool]) -> Double {
        var total = 0
        var count = 0
        for (earlier, later) in zip(pictures, pictures.dropFirst())
        where earlier.bytes.count == isSteady.count && later.bytes.count == isSteady.count {
            for (index, steady) in isSteady.enumerated() where !steady {
                total += abs(Int(earlier.bytes[earlier.bytes.startIndex + index])
                             - Int(later.bytes[later.bytes.startIndex + index]))
                count += 1
            }
        }
        return count > 0 ? Double(total) / Double(count) : 0
    }

    /// The box's middle is in the outer quarter of the picture both ways, where network logos sit.
    static func isInCorner(_ rect: CGRect, of frame: CGSize) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        let across = rect.midX / frame.width
        let down = rect.midY / frame.height
        return (across < 0.25 || across > 0.75) && (down < 0.25 || down > 0.75)
    }
}
