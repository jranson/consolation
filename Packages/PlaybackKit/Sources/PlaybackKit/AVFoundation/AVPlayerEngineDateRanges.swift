//
//  AVPlayerEngineDateRanges.swift
//  PlaybackKit
//
//  The stream's clock and its `EXT-X-DATERANGE` tags, through AVPlayer: `AVPlayerItem.currentDate()` for the
//  playing position, and an `AVPlayerItemMetadataCollector` for the date ranges, which AVPlayer reads from every
//  media playlist it loads. The engine keeps the newest `maxDateRanges`.
//

import AVFoundation
import Foundation

extension AVPlayerEngine {
    static let maxDateRanges = 200

    /// The stream's own clock (`EXT-X-PROGRAM-DATE-TIME`) when it has one; otherwise, for live content, the time
    /// now less the distance behind the live edge.
    public func playingDate() -> Date? {
        if isItemReady, let date = player.currentItem?.currentDate() { return date }
        return estimatedPlayingDate()
    }

    func collectDateRanges(from item: AVPlayerItem, token: Int) {
        dateRanges = []
        let collector = DateRangeCollector { [weak self] ranges in
            guard let self, self.isCurrent(token) else { return }
            self.merge(ranges)
        }
        dateRangeCollector = collector
        item.add(collector.output)
    }

    private func merge(_ ranges: [PlaybackDateRange]) {
        var byID = Dictionary(dateRanges.map { ($0.id, $0) }) { first, _ in first }
        for range in ranges { byID[range.id] = range }
        let sorted = byID.values.sorted { $0.start < $1.start }
        let kept = Array(sorted.suffix(Self.maxDateRanges))
        if kept != dateRanges { dateRanges = kept }
    }
}

/// Receives an item's date-range metadata groups on the main queue and hands them over as `PlaybackDateRange`s
/// once their attribute values have loaded.
nonisolated final class DateRangeCollector: NSObject, AVPlayerItemMetadataCollectorPushDelegate {
    let output: AVPlayerItemMetadataCollector
    private let deliver: @MainActor ([PlaybackDateRange]) -> Void

    init(deliver: @escaping @MainActor ([PlaybackDateRange]) -> Void) {
        output = AVPlayerItemMetadataCollector(identifiers: nil, classifyingLabels: nil)
        self.deliver = deliver
        super.init()
        output.setDelegate(self, queue: .main)
    }

    func metadataCollector(_ metadataCollector: AVPlayerItemMetadataCollector,
                           didCollect metadataGroups: [AVDateRangeMetadataGroup], indexesOfNewGroups: IndexSet,
                           indexesOfModifiedGroups: IndexSet) {
        let changed = indexesOfNewGroups.union(indexesOfModifiedGroups).compactMap { index in
            index < metadataGroups.count ? metadataGroups[index] : nil
        }
        let pending = changed.compactMap(Pending.init)
        guard !pending.isEmpty else { return }
        let deliver = deliver
        Task { @MainActor in
            var ranges: [PlaybackDateRange] = []
            for group in pending { ranges.append(await group.range()) }
            deliver(ranges)
        }
    }

    /// A group's fixed facts, read at once, and its items, whose values load later.
    private struct Pending: @unchecked Sendable {
        let id: String
        let rangeClass: String?
        let start: Date
        let end: Date?
        let items: [(name: String, item: AVMetadataItem)]

        init?(_ group: AVDateRangeMetadataGroup) {
            guard let id = group.uniqueID, !id.isEmpty else { return nil }
            self.id = id
            rangeClass = group.classifyingLabel
            start = group.startDate
            end = group.endDate
            items = group.items.compactMap { item in
                let fromIdentifier = item.identifier?.rawValue.split(separator: "/").last.map(String.init)
                return ((item.key as? String) ?? fromIdentifier).map { ($0, item) }
            }
        }

        func range() async -> PlaybackDateRange {
            var attributes: [String: String] = [:]
            for (name, item) in items {
                if let value = try? await item.load(.stringValue) { attributes[name] = value }
            }
            return PlaybackDateRange(id: id, rangeClass: rangeClass, start: start, end: end, attributes: attributes)
        }
    }
}
