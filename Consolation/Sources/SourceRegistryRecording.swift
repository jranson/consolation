//
//  SourceRegistryRecording.swift
//  Consolation
//
//  The Record menu's calls (`RecordingController.Recorder`), sent to the library server the playing item comes from.
//  In Debug builds, `-ConsolationTestRecording YES` swaps in a stand-in that records anything, with no server.
//

import Foundation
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
        Self(options: { item in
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
        return Self(options: { _ in
            let start = Date.now.addingTimeInterval(-600)
            return RecordingOptions(program: ChannelGuide.Programme(title: "Test Program", start: start,
                                                                    end: start.addingTimeInterval(3600)),
                                    canRecordProgram: true, canRecordSeries: true, recording: state.recording)
        }, record: { _, _, _ in
            state.start()
        }, recordSeries: { _, _ in
            state.start()
        }, stop: { _, _, _ in
            state.recording = nil
        }, extend: { _, _, end, _ in
            state.recording?.end = end
            return state.start()
        })
    }
    #endif
}

#if DEBUG
/// The stand-in recorder's one recording.
private final class StandInRecordings {
    var recording: RecordingStatus?

    func start() -> RecordingStatus {
        let made = recording ?? RecordingStatus(id: "test-recording", state: .recording, title: "Test Program",
                                                start: .now, end: .now.addingTimeInterval(3000))
        recording = made
        return made
    }
}
#endif
