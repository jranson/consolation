//
//  SourceRegistryGuide.swift
//  Consolation
//
//  Where the Live TV guide comes from (`GuideModel.Provider`): every library server the user added that has a guide,
//  in the order they were added (the same server records what is picked in the grid), then the XMLTV guide the user
//  gave an address for, then what the tuners' own multiplexes said over the air; a channel takes the first that
//  lists it.
//  In Debug builds, `-ConsolationTestGuide YES` swaps in a stand-in guide for stand-in channels, with no server.
//

import Foundation
import HTTPMPEG2Kit
import MediaSourceKit

extension GuideModel.Provider {
    /// The app's: the sources, or in Debug UI tests the stand-in.
    static func app(_ registry: SourceRegistry, xmltv: XMLTVGuideStore, broadcast: BroadcastGuideCollector) -> Self {
        #if DEBUG
        if GuideModel.usesStandIn { return standIn() }
        #endif
        return sources(registry, xmltv: xmltv, broadcast: broadcast)
    }

    static func sources(_ registry: SourceRegistry, xmltv: XMLTVGuideStore,
                        broadcast: BroadcastGuideCollector) -> Self {
        Self(windows: { start, end in
            var windows: [GuideWindow] = []
            for source in registry.librarySources {
                if let window = try? await source.guide(from: start, to: end) { windows.append(window) }
            }
            windows += await xmltv.windows(from: start, to: end)
            await broadcast.prune(before: start)
            let onAir = await broadcast.window(from: start, to: end)
            if !onAir.listings.isEmpty { windows.append(onAir) }
            return windows
        }, record: { source, handle, key in
            try await server(registry, source).recordAlternative(handle, key: key)
        }, recordSeries: { source, handle, key in
            try await server(registry, source).recordSeries(airing: handle, key: key)
        }, cancel: { source, recording, key in
            try await server(registry, source).stopRecording(recording, key: key)
        })
    }

    private static func server(_ registry: SourceRegistry, _ source: SourceID) throws -> any LibraryServerSource {
        guard let server = registry.librarySource(source) else { throw RecordingFailure.failed(nil) }
        return server
    }
}

extension [LiveChannel] {
    /// The channels as an XMLTV guide matches them: key and lineup name.
    var lineupForGuide: [XMLTVGuide.LineupChannel] {
        compactMap { channel in
            ChannelKey(stringValue: channel.key).map { XMLTVGuide.LineupChannel(key: $0, name: channel.name) }
        }
    }
}

#if DEBUG
extension GuideModel {
    /// `-ConsolationTestGuide YES` (UI tests): stand-in channels with a stand-in guide; no tuner and no server.
    static var usesStandIn: Bool { UserDefaults.standard.bool(forKey: "ConsolationTestGuide") }

    static let standInSource = "Test"

    /// Three channels that can't be tuned (a documentation address, no routes).
    static var standInChannels: [LiveChannel] {
        [("9.1", "TEST"), ("9.2", "TESTTWO"), ("20.1", "TESTTHREE")].compactMap { number, name in
            guard let url = URL(string: "http://192.0.2.1/auto/v\(number)") else { return nil }
            return LiveChannel(key: ChannelKey(source: standInSource, guideNumber: number).stringValue,
                               guideNumber: number, name: name, streamURL: url, isHD: true, favorite: .app)
        }
    }
}

extension GuideModel.Provider {
    /// Hour-long programmes on 9.1 and half-hour ones on 9.2 for twelve hours, numbered from the window's start;
    /// nothing on 20.1. Recording one marks it in memory.
    static func standIn() -> Self {
        let state = StandInGuide()
        return Self(windows: { start, end in
            [GuideWindow(start: start, end: end, listings: [
                state.listing("9.1", "Hour", every: 3600, from: start, to: end),
                state.listing("9.2", "Half", every: 1800, from: start, to: end)
            ])]
        }, record: { _, handle, _ in
            state.recorded.insert(handle)
            return RecordingStatus(id: handle, state: .scheduled)
        }, recordSeries: { _, handle, _ in
            state.recorded.insert(handle)
            return RecordingStatus(id: handle, state: .scheduled)
        }, cancel: { _, recording, _ in
            state.recorded.remove(recording)
        })
    }
}

private final class StandInGuide {
    var recorded: Set<String> = []

    func listing(_ number: String, _ name: String, every length: TimeInterval, from start: Date,
                 to end: Date) -> GuideListing {
        let source = SourceID(raw: "test")
        var airings: [GuideAiring] = []
        var from = start
        var index = 1
        while from < end {
            let handle = "\(number)-\(Int(from.timeIntervalSince1970))"
            let program = ChannelGuide.Programme(title: "\(name) \(index)", start: from,
                                                 end: from.addingTimeInterval(length))
            airings.append(GuideAiring(id: handle, program: program, summary: "About \(name) \(index).",
                                       recordHandle: handle, canRecordSeries: true,
                                       recordingID: recorded.contains(handle) ? handle : nil))
            from = program.end
            index += 1
        }
        return GuideListing(channel: ChannelKey(source: GuideModel.standInSource, guideNumber: number),
                            item: MediaItemID(source: source, key: number), airings: airings)
    }
}
#endif
