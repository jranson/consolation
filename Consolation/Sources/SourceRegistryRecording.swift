//
//  SourceRegistryRecording.swift
//  Consolation
//
//  The Record menu's calls (`RecordingController.Recorder`), sent to the library server that records what plays: the
//  server a live item comes from, or, for a channel played straight from a tuner, the first server that carries the
//  same channel (the same lineup source and guide number).
//  In Debug builds, `-ConsolationTestRecording YES` swaps in a stand-in that records anything, with no server.
//

import Foundation
import HTTPMPEG2Kit
import MediaSourceKit

extension RecordingController.Recorder {
    /// The app's: the sources, or in Debug UI tests the stand-in.
    static func app(_ registry: SourceRegistry) -> Self {
        #if DEBUG
        if RecordingController.recordsAnything { return standIn() }
        #endif
        return sources(registry)
    }

    /// Each call goes to the item's library server; an item from anything else records nothing.
    static func sources(_ registry: SourceRegistry) -> Self {
        Self(target: { playing in
            await registry.recordingTarget(for: playing)
        }, options: { item in
            guard let source = registry.librarySource(item.source) else { return nil }
            return try? await source.recordingOptions(for: item)
        }, record: { item, start, key in
            try await server(registry, item).record(item, from: start, key: key)
        }, recordSeries: { item, key in
            try await server(registry, item).recordSeries(item, key: key)
        }, stop: { item, recording, key in
            try await server(registry, item).stopRecording(recording, key: key)
        }, extend: { item, recording, end, key in
            try await server(registry, item).extendRecording(recording, until: end, key: key)
        }, recordAlternative: { item, alternative, key in
            try await server(registry, item).recordAlternative(alternative, key: key)
        }, stream: { item in
            if case .media(let media)? = try? await registry.libraryPlayback(for: item) { return media }
            return nil
        })
    }

    private static func server(_ registry: SourceRegistry, _ item: MediaItemID) throws -> any LibraryServerSource {
        guard let source = registry.librarySource(item.source) else { throw RecordingFailure.failed(nil) }
        return source
    }

    #if DEBUG
    /// UI tests: a programme on now for whatever plays, recorded and stopped in memory.
    static func standIn() -> Self {
        let state = StandInRecordings()
        // `-ConsolationTestRecordingTuner YES`: what plays counts as a tuner's channel (the hand-off offer).
        // `-ConsolationTestRecordingConflict YES`: the first Record press meets a tuner conflict with another airing.
        let fromTuner = UserDefaults.standard.bool(forKey: "ConsolationTestRecordingTuner")
        state.conflicts = UserDefaults.standard.bool(forKey: "ConsolationTestRecordingConflict")
        return Self(target: { _ in
            RecordingTarget(item: MediaItemID(source: SourceID(raw: "test"), key: "test"), isTunerChannel: fromTuner)
        }, options: { _ in
            let start = Date.now.addingTimeInterval(-600)
            return RecordingOptions(program: ChannelGuide.Programme(title: "Test Program", start: start,
                                                                    end: start.addingTimeInterval(3600)),
                                    canRecordProgram: true, canRecordSeries: true, recording: state.recording)
        }, record: { _, _, _ in
            try state.refuseOnce()
            return state.start()
        }, recordSeries: { _, _ in
            state.start()
        }, stop: { _, _, _ in
            state.recording = nil
        }, extend: { _, _, end, _ in
            state.recording?.end = end
            return state.start()
        }, recordAlternative: { _, _, _ in
            RecordingStatus(id: "test-alternative", state: .scheduled, title: "Test Program")
        })
    }
    #endif
}

extension SourceRegistry {
    /// The DVR channel for what plays: a library server's live item itself; for a tuner's channel, the same channel
    /// on the first library server that carries it. Asks only servers the user added.
    func recordingTarget(for playing: PlayingItem) async -> RecordingTarget? {
        switch playing {
        case .media(let media):
            guard media.isLive, librarySource(media.item.source) != nil else { return nil }
            return RecordingTarget(item: media.item)
        case .channel(let channel):
            guard let key = ChannelKey(stringValue: channel.key) else { return nil }
            for source in librarySources {
                if let item = await source.liveChannel(for: key) {
                    return RecordingTarget(item: item, isTunerChannel: true)
                }
            }
            return nil
        case .url:
            return nil
        }
    }
}

#if DEBUG
/// The stand-in recorder's one recording.
private final class StandInRecordings {
    var recording: RecordingStatus?
    var conflicts = false

    /// The first press meets a conflict that offers tomorrow's airing.
    func refuseOnce() throws {
        guard conflicts else { return }
        conflicts = false
        let start = Date.now.addingTimeInterval(86_400)
        let later = ChannelGuide.Programme(title: "Test Program", start: start, end: start.addingTimeInterval(3600))
        throw RecordingFailure.tunerConflict(RecordingConflict(
            detail: "Every tuner is booked.", conflicting: ["Other Program"],
            alternatives: [RecordingAlternative(id: "test-airing", program: later, channelName: "9.1 TEST")]))
    }

    func start() -> RecordingStatus {
        let made = recording ?? RecordingStatus(id: "test-recording", state: .recording, title: "Test Program",
                                                start: .now, end: .now.addingTimeInterval(3000))
        recording = made
        return made
    }
}
#endif
