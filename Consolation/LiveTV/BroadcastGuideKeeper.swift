//
//  BroadcastGuideKeeper.swift
//  Consolation
//
//  Keeps the guide read over the air across launches: Caches/<bundle ID>/guide/broadcast-guide.json, written a few
//  seconds after the collector reports new programmes or a sweep visits a station group, and read back at launch, so
//  the grid has titles before any tuner is touched again. It also keeps when each station group was last visited, so
//  a relaunch doesn't tune again the ones a sweep read within the sweeper's interval (stations that send fewer hours
//  than the sweeps want would otherwise be visited at every launch). The system may purge it; the next sweep reads
//  the air again. File work runs off the main actor.
//

import Foundation
import MediaSourceKit

final class BroadcastGuideKeeper {
    static let saveDelay: Duration = .seconds(5)

    private nonisolated struct Saved: Codable {
        var version = 1
        var listings: [GuideListing]
        /// Station groups (opaque names) and when they were last visited; absent in files from before it was kept.
        var visits: [String: Date]?
    }

    let collector: BroadcastGuideCollector
    let sweeper: BroadcastGuideSweeper
    private let file: URL
    private var pendingSave: Task<Void, Never>?

    init(collector: BroadcastGuideCollector, sweeper: BroadcastGuideSweeper,
         file: URL = XMLTVGuideStore.defaultDirectory.appending(path: "broadcast-guide.json",
                                                                directoryHint: .notDirectory)) {
        self.collector = collector
        self.sweeper = sweeper
        self.file = file
    }

    /// Hands the collector what an earlier launch kept, without what has ended, and the sweeper its recent visits.
    func restore() async {
        guard let kept = await Self.load(file) else { return }
        await sweeper.remember(kept.visits ?? [:])
        await collector.restore(kept.listings, endingAfter: .now)
    }

    /// The collector has something new or a sweep visited a station group: saves shortly, once for a burst.
    func changed() {
        pendingSave?.cancel()
        let collector = collector
        let sweeper = sweeper
        let file = file
        pendingSave = Task {
            try? await Task.sleep(for: Self.saveDelay)
            guard !Task.isCancelled else { return }
            await Self.save(Saved(listings: await collector.snapshot(), visits: await sweeper.visits()), to: file)
        }
    }

    /// Waits for a save that is due (tests).
    func waitForSave() async {
        await pendingSave?.value
    }

    @concurrent
    private nonisolated static func load(_ file: URL) async -> Saved? {
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.version == 1 else { return nil }
        return saved
    }

    @concurrent
    private nonisolated static func save(_ saved: Saved, to file: URL) async {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
