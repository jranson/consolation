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
        var alternatives: [String] = []
        var optionReads = 0

        var recorder: RecordingController.Recorder {
            RecordingController.Recorder(target: { playing in
                if case .channel = playing { return RecordingTarget(item: item, isTunerChannel: true) }
                return nil
            }, options: { _ in
                self.optionReads += 1
                return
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
            }, recordAlternative: { _, alternative, _ in
                self.alternatives.append(alternative)
                return RecordingStatus(id: "rec-2", state: .scheduled)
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
        dvr.failures = [.tunerConflict(RecordingConflict(detail: "Every tuner is booked.",
                                                         conflicting: ["Other Show: Finale"]))]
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

    @Test func aConflictWithOtherAiringsOpensTheSheetAndRecordsTheChosenOne() async {
        let dvr = FakeDVR()
        let later = ChannelGuide.Programme(title: "College Football", start: .now.addingTimeInterval(86_400),
                                           end: .now.addingTimeInterval(90_000))
        let other = RecordingAlternative(id: "airing-2", program: later, channelName: "9.1 KDDD")
        dvr.failures = [.tunerConflict(RecordingConflict(conflicting: ["Other Show"], alternatives: [other]))]
        let controller = RecordingController(recorder: dvr.recorder)
        await controller.select(Self.item)
        await controller.record(from: .programStart)
        #expect(controller.problem == nil)
        #expect(controller.conflict?.details.alternatives == [other])

        await controller.record(other)
        #expect(dvr.alternatives == ["airing-2"])
        #expect(controller.conflict == nil)
        #expect(controller.recording == nil)
        #expect(controller.notice?.contains("College Football") == true)
    }

    @Test func recordingATunerChannelOffersTheServersStreamOnce() async {
        let dvr = FakeDVR()
        let controller = RecordingController(recorder: dvr.recorder)
        await controller.select(Self.item, fromTuner: true)
        #expect(controller.handOff == nil)
        await controller.record(from: .now)
        #expect(controller.handOff?.item == Self.item)

        // Dismissed: reading the options again doesn't offer it again.
        controller.handOff = nil
        await controller.extend()
        #expect(controller.handOff == nil)
    }

    @Test func aServersOwnChannelNeverOffersAHandOff() async {
        let dvr = FakeDVR()
        let controller = RecordingController(recorder: dvr.recorder)
        await controller.select(Self.item)
        await controller.record(from: .now)
        #expect(controller.isRecording)
        #expect(controller.handOff == nil)
    }

    @Test func aRecordingEventReadsTheOptionsAgainAndMarksTheChannel() async throws {
        let dvr = FakeDVR()
        let controller = RecordingController(recorder: dvr.recorder)
        await controller.select(Self.item)
        let reads = dvr.optionReads
        let started = RecordingStatus(id: "rec-9", state: .recording)
        dvr.recording = started
        controller.changed(.recording(started, channel: Self.item, problem: nil), from: Self.item.source)
        #expect(controller.active[Self.item] == started)
        try await Task.sleep(for: .milliseconds(600))
        #expect(dvr.optionReads == reads + 1)
        #expect(controller.isRecording)

        dvr.recording = nil
        let ended = RecordingStatus(id: "rec-9", state: .completed)
        controller.changed(.recording(ended, channel: Self.item, problem: nil), from: Self.item.source)
        #expect(controller.active[Self.item] == nil)
        try await Task.sleep(for: .milliseconds(600))
        #expect(!controller.isRecording)
    }

    @Test func aFailedRecordingShowsANotice() {
        let controller = RecordingController(recorder: FakeDVR().recorder)
        controller.changed(.recording(RecordingStatus(id: "rec-3", state: .failed), channel: nil,
                                      problem: "The channel's signal was lost."), from: Self.item.source)
        #expect(controller.notice == "A recording failed. The channel's signal was lost.")
    }

    @Test func withEventsTheOptionsAreReadAgainWhenTheProgramEnds() async {
        let controller = RecordingController(recorder: FakeDVR().recorder)
        await controller.select(Self.item)
        #expect(controller.refreshDelay(at: .now) == RecordingController.refreshInterval)
        controller.changed(.following(true), from: Self.item.source)
        let delay = controller.refreshDelay(at: Self.program.end.addingTimeInterval(-60))
        #expect(delay == .seconds(62))
        controller.changed(.following(false), from: Self.item.source)
        #expect(controller.refreshDelay(at: .now) == RecordingController.refreshInterval)
    }

    @Test func aReplacedFollowerLeavesTheNextOnesOptionsAlone() async throws {
        let dvr = FakeDVR()
        let controller = RecordingController(recorder: dvr.recorder)
        let channel = LiveChannel(key: "tvch:Antenna:9.1", guideNumber: "9.1", name: "KDDD",
                                  streamURL: URL(string: "http://192.0.2.10:5004/auto/v9.1")!, isHD: true,
                                  favorite: .none)
        let first = Task { await controller.follow(.channel(channel)) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(controller.options != nil)
        // The item changes: the next follower starts, then the first one is cancelled and cleans up.
        let second = Task { await controller.follow(.channel(channel)) }
        try await Task.sleep(for: .milliseconds(100))
        first.cancel()
        await first.value
        #expect(controller.options != nil)
        #expect(controller.isTunerChannel)
        second.cancel()
        await second.value
        #expect(controller.options == nil)
    }
}
