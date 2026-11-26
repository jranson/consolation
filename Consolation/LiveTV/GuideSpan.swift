//
//  GuideSpan.swift
//  Consolation
//
//  The stretch of time the guide grid shows (whole half-hours, starting `offset` half-hours after the one that
//  contains now) and how a channel's schedule is cut into the cells of its row.
//

import Foundation
import MediaSourceKit

nonisolated struct GuideSpan: Hashable {
    static let slotLength = GuideTimeSlots.slotLength
    /// An airing with less than this in view at an edge of the span gives its place to its neighbor.
    static let sliver: TimeInterval = 4 * 60

    let start: Date
    let slotCount: Int

    init(now: Date, offset: Int, slotCount: Int, calendar: Calendar = .current) {
        let first = GuideTimeSlots.slots(containing: now, count: 1, calendar: calendar).first ?? now
        start = first.addingTimeInterval(Double(max(offset, 0)) * Self.slotLength)
        self.slotCount = max(slotCount, 1)
    }

    var length: TimeInterval { Double(slotCount) * Self.slotLength }
    var end: Date { start.addingTimeInterval(length) }
    var slots: [Date] { (0..<slotCount).map { start.addingTimeInterval(Double($0) * Self.slotLength) } }

    /// Where `date` falls across the span, 0...1; nil outside it.
    func position(of date: Date) -> Double? {
        guard date >= start, date < end else { return nil }
        return date.timeIntervalSince(start) / length
    }

    /// A row's cells, edge to edge: each airing in view, cut at the span's edges, with the stretches the guide
    /// doesn't cover as gaps.
    func cells(for listing: GuideListing?) -> [GuideCell] {
        var cells: [GuideCell] = []
        var cursor = start
        for airing in listing?.airings(from: start, to: end) ?? [] {
            let from = max(airing.program.start, start)
            let until = min(airing.program.end, end)
            guard until > cursor else { continue }
            if from.timeIntervalSince(cursor) >= 60 {
                cells.append(GuideCell(gapFrom: cursor, to: from))
            }
            cells.append(GuideCell(airing: airing, start: max(from, cursor), end: until,
                                   startsEarlier: airing.program.start < start,
                                   continuesLater: airing.program.end > end))
            cursor = until
        }
        if end.timeIntervalSince(cursor) >= 60 || cells.isEmpty {
            cells.append(GuideCell(gapFrom: cursor, to: end))
        }
        return absorbingSlivers(cells)
    }

    /// A few minutes of a programme at either edge make a cell too narrow to read or to focus.
    private func absorbingSlivers(_ cells: [GuideCell]) -> [GuideCell] {
        var cells = cells
        if cells.count > 1, let first = cells.first, first.length < Self.sliver {
            cells.removeFirst()
            cells[0].start = first.start
        }
        if cells.count > 1, let last = cells.last, last.length < Self.sliver {
            cells.removeLast()
            cells[cells.count - 1].end = last.end
        }
        return cells
    }

    /// How many half-hours to move later so the airing after `cell` comes into view, keeping `cell` in view.
    func stepsLater(past cell: GuideCell) -> Int {
        let beyond = (cell.airing?.program.end ?? end).timeIntervalSince(end)
        let steps = Int((max(beyond, 0) / Self.slotLength).rounded(.up)) + 1
        return min(max(steps, 1), max(slotCount - 1, 1))
    }

    /// How many half-hours to move earlier so the airing before `cell` comes into view, keeping `cell` in view.
    func stepsEarlier(before cell: GuideCell) -> Int {
        let before = start.timeIntervalSince(cell.airing?.program.start ?? start)
        let steps = Int((max(before, 0) / Self.slotLength).rounded(.up)) + 1
        return min(max(steps, 1), max(slotCount - 1, 1))
    }
}

/// One cell of a guide row: an airing (the part of it in view), or a stretch without guide data.
nonisolated struct GuideCell: Identifiable, Hashable {
    let id: String
    /// Nil for a gap.
    let airing: GuideAiring?
    var start: Date
    var end: Date
    /// The airing began before the span, or runs past its end.
    var startsEarlier = false
    var continuesLater = false

    init(airing: GuideAiring, start: Date, end: Date, startsEarlier: Bool, continuesLater: Bool) {
        id = airing.id
        self.airing = airing
        self.start = start
        self.end = end
        self.startsEarlier = startsEarlier
        self.continuesLater = continuesLater
    }

    init(gapFrom start: Date, to end: Date) {
        id = "gap-\(Int(start.timeIntervalSince1970))"
        airing = nil
        self.start = start
        self.end = end
    }

    var length: TimeInterval { end.timeIntervalSince(start) }

    func isOn(at date: Date) -> Bool {
        guard let program = airing?.program else { return false }
        return program.start <= date && date < program.end
    }
}
