//
//  RecordingControllerTests.swift
//  ConsolationTests
//
//  The Record menu's presses against a fake DVR: one key per press, kept on the retry, the server's view of the
//  recording afterwards, and refusals explained.
//

import Foundation
import MediaSourceKit
import Testing
@testable import Consolation

@MainActor
struct RecordingControllerTests {
    private static let item = MediaItemID(source: SourceID(raw: "bullpen:den"), key: "ch:bullpen:ch/antenna-9-1")
    private static let program = ChannelGuide.Programme(title: "College Football", episodeTitle: "Valley at Ridge",
                                                        start: .now.addingTimeInterval(-600),
                                                        end: .now.addingTimeInterval(3000))

    /// A DVR that records in memory and can be told to fail.
    @MainActor
    private final class FakeDVR {
        var recording: RecordingStatus?
        var keys: [UUID] = []
        var failures: [RecordingFailure] = []
        var stopped: [String] = []

        var recorder: RecordingController.Recorder {
            RecordingController.Recorder(options: { _ in
                RecordingOptions(program: program, canRecordProgram: true, canRecordSeries: false,
                                 recording: self.recording)
            }, record: { _, _, key in
                self.keys.append(key)
                if !self.failures.isEmpty { throw self.failures.removeFirst() }
                let made = RecordingStatus(id: "rec-1", state: .recording, title: program.fullTitle,
                                           start: program.start, end: program.end)
                self.recording = made
                return made
            }, recordSeries: { _, _ in nil }, stop: { _, id, _ in
                self.stopped.append(id)
                self.recording = nil
            }, extend: { _, _, end, _ in
                self.recording?.end = end
                return self.recording ?? RecordingStatus(id: "rec-1", state: .recording)
            })
        }
    }

    @Test func recordingShowsTheServersRecordingAndStopClearsIt() async {
        let dvr = FakeDVR()
        let controller = RecordingController(recorder: dvr.recorder)
        await controller.select(Self.item)
        #expect(controller.options?.program.fullTitle == "College Football: Valley at Ridge")
        #expect(controller.recording == nil)

        await controller.record(from: .programStart)
        #expect(controller.isRecording)
        #expect(controller.problem == nil)

        await controller.stop()
        #expect(dvr.stopped == ["rec-1"])
        #expect(controller.recording == nil)
    }

    @Test func aFailedRequestIsRetriedOnceWithTheSameKey() async {
        let dvr = FakeDVR()
        dvr.failures = [.failed("timed out")]
        let controller = RecordingController(recorder: dvr.recorder)
        await controller.select(Self.item)
        await controller.record(from: .now)
        #expect(dvr.keys.count == 2)
        #expect(Set(dvr.keys).count == 1)
        #expect(controller.isRecording)

        // The next press is a new key.
        await controller.stop()
        await controller.record(from: .now)
        #expect(Set(dvr.keys).count == 2)
    }

    @Test func aConflictIsExplainedAndNotRetried() async {
        let dvr = FakeDVR()
        dvr.failures = [.tunerConflict(detail: "Every tuner is booked.", conflicting: ["Other Show: Finale"])]
        let controller = RecordingController(recorder: dvr.recorder)
        await controller.select(Self.item)
        await controller.record(from: .programStart)
        #expect(dvr.keys.count == 1)
        #expect(controller.recording == nil)
        #expect(controller.problem?.title == "No Tuner Is Free")
        #expect(controller.problem?.message.contains("Other Show: Finale") == true)
    }

    @Test func extendingAddsHalfAnHourToTheEnd() async {
        let dvr = FakeDVR()
        let controller = RecordingController(recorder: dvr.recorder)
        await controller.select(Self.item)
        await controller.record(from: .now)
        await controller.extend()
        #expect(controller.recording?.end == Self.program.end.addingTimeInterval(30 * 60))
    }

    @Test func nothingIsSentWithoutAnItem() async {
        let dvr = FakeDVR()
        let controller = RecordingController(recorder: dvr.recorder)
        await controller.record(from: .now)
        #expect(dvr.keys.isEmpty)
    }
}
