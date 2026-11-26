//
//  GuideTests.swift
//  ConsolationTests
//
//  The Live TV guide: how a channel's schedule is cut into a row's cells, how the grid steps through time, and the
//  guide model's reads and Record presses against a scripted provider.
//

import Foundation
import HTTPMPEG2Kit
import MediaSourceKit
import Testing
@testable import Consolation

@MainActor
@Suite("Guide", .timeLimit(.minutes(1)))
struct GuideTests {
    /// 2026-11-21 20:10 UTC; the tests' calendar is UTC, so the half-hour that contains it starts at 20:00.
    static let now = Date(timeIntervalSince1970: 1_795_291_800)
    static let slot = Date(timeIntervalSince1970: 1_795_291_200)
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    static func airing(_ name: String, _ from: Double, _ until: Double, recording: String? = nil) -> GuideAiring {
        GuideAiring(id: name, program: .init(title: name, start: slot.addingTimeInterval(from * 60),
                                             end: slot.addingTimeInterval(until * 60)),
                    recordHandle: "handle-" + name, canRecordSeries: true, recordingID: recording)
    }

    static let channel = LiveChannel(key: "tvch:Antenna:9.1", guideNumber: "9.1", name: "KDDD",
                                     streamURL: URL(string: "http://192.0.2.1/auto/v9.1")!, isHD: true,
                                     favorite: .none)
    static let server = SourceID(raw: "bullpen:test")

    static func listing(_ airings: [GuideAiring]) -> GuideListing {
        GuideListing(channel: ChannelKey(source: "antenna", guideNumber: "9.1"),
                     item: MediaItemID(source: server, key: "ch:9.1"), airings: airings)
    }

    static func span(offset: Int = 0, slots: Int = 4) -> GuideSpan {
        GuideSpan(now: now, offset: offset, slotCount: slots, calendar: utc)
    }

    // MARK: - Cells

    @Test func aSpanStartsOnTheHalfHourAndStepsByHalfHours() {
        #expect(Self.span().start == Self.slot)
        #expect(Self.span().end == Self.slot.addingTimeInterval(7200))
        #expect(Self.span(offset: 3).start == Self.slot.addingTimeInterval(5400))
        #expect(Self.span().position(of: Self.slot.addingTimeInterval(3600)) == 0.5)
        #expect(Self.span(offset: 1).position(of: Self.now) == nil)
    }

    @Test func aRowsCellsFillTheSpanCutAtItsEdgesWithGapsWhereTheGuideIsSilent() {
        let listing = Self.listing([Self.airing("early", -30, 30), Self.airing("mid", 30, 60),
                                    Self.airing("late", 90, 180)])
        let cells = Self.span().cells(for: listing)
        #expect(cells.map(\.id) == ["early", "mid", "gap-\(Int(Self.slot.timeIntervalSince1970) + 3600)", "late"])
        #expect(cells.map { $0.length / 60 } == [30, 30, 30, 30])
        #expect(cells[0].startsEarlier)
        #expect(!cells[0].continuesLater)
        #expect(cells[3].continuesLater)
        #expect(cells[0].isOn(at: Self.now))
        #expect(!cells[1].isOn(at: Self.now))
    }

    @Test func aChannelWithoutAGuideIsOneGap() {
        let cells = Self.span().cells(for: nil)
        #expect(cells.count == 1)
        #expect(cells[0].airing == nil)
        #expect(cells[0].length == 7200)
    }

    @Test func aFewMinutesAtAnEdgeGoToTheNeighbor() {
        let listing = Self.listing([Self.airing("tail", -60, 2), Self.airing("main", 2, 118),
                                    Self.airing("head", 118, 180)])
        let cells = Self.span().cells(for: listing)
        #expect(cells.map(\.id) == ["main"])
        #expect(cells[0].length == 7200)
    }

    @Test func steppingPastAnEdgeBringsTheNeighboringAiringIntoView() {
        let span = Self.span()
        let long = Self.span().cells(for: Self.listing([Self.airing("game", 60, 300)]))[1]
        // It runs three hours past the span, but the span never moves so far that it leaves the cell behind.
        #expect(span.stepsLater(past: long) == 3)
        let exact = Self.span().cells(for: Self.listing([Self.airing("show", 60, 120)]))[1]
        #expect(span.stepsLater(past: exact) == 1)
        let later = Self.span(offset: 4)
        let begun = later.cells(for: Self.listing([Self.airing("film", 90, 240)]))[0]
        #expect(later.stepsEarlier(before: begun) == 2)
    }

    // MARK: - The model

    final class Script {
        var listings: [GuideListing] = []
        var asked: [Date] = []
        var recorded: [String] = []
        var cancelled: [String] = []
        var failure: RecordingFailure?

        var provider: GuideModel.Provider {
            GuideModel.Provider(windows: { start, end in
                self.asked.append(start)
                return [GuideWindow(start: start, end: end, listings: self.listings)]
            }, record: { _, handle, _ in
                if let failure = self.failure { throw failure }
                self.recorded.append(handle)
                return RecordingStatus(id: "rec-" + handle, state: .scheduled)
            }, recordSeries: { _, handle, _ in
                self.recorded.append("series-" + handle)
                return nil
            }, cancel: { _, recording, _ in
                self.cancelled.append(recording)
            })
        }
    }

    @Test func theGuideIsReadForTheHalfHourThatContainsNowAndFoundByChannelKey() async {
        let script = Script()
        script.listings = [Self.listing([Self.airing("show", 0, 60)])]
        let guide = GuideModel(provider: script.provider)
        #expect(!guide.hasData)
        await guide.load(at: Self.now, calendar: Self.utc)
        #expect(script.asked == [Self.slot])
        #expect(guide.hasData)
        // The tuner says "Antenna", the server "antenna".
        #expect(guide.listing(for: Self.channel)?.airings.map(\.id) == ["show"])
        #expect(guide.airing(on: Self.channel.key, at: Self.now)?.id == "show")
        #expect(guide.airing(on: Self.channel.key, at: Self.slot.addingTimeInterval(3600)) == nil)
    }

    @Test func theNextReadComesAtTheNextHalfHourOrAfterTenMinutes() {
        #expect(GuideModel.delay(after: Self.now, calendar: Self.utc) == 600)
        let late = Self.slot.addingTimeInterval(28 * 60)
        #expect(GuideModel.delay(after: late, calendar: Self.utc) == 121)
    }

    @Test func recordingAnAiringMarksItAndCancellingClearsIt() async {
        let script = Script()
        let show = Self.airing("show", 0, 60)
        script.listings = [Self.listing([show])]
        let guide = GuideModel(provider: script.provider)
        await guide.load(at: Self.now, calendar: Self.utc)
        // The provider's next window says what the press did.
        script.listings = [Self.listing([Self.airing("show", 0, 60, recording: "rec-handle-show")])]
        await guide.record(show, on: Self.channel)
        #expect(script.recorded == ["handle-show"])
        let marked = guide.listing(for: Self.channel)?.airings.first
        #expect(marked?.recordingID == "rec-handle-show")
        script.listings = [Self.listing([show])]
        if let marked { await guide.cancelRecording(of: marked, on: Self.channel) }
        #expect(script.cancelled == ["rec-handle-show"])
        #expect(guide.listing(for: Self.channel)?.airings.first?.recordingID == nil)
        await guide.recordSeries(show, on: Self.channel)
        #expect(script.recorded.last == "series-handle-show")
    }

    @Test func aRefusedPressIsExplained() async {
        let script = Script()
        let show = Self.airing("show", 0, 60)
        script.listings = [Self.listing([show])]
        script.failure = .storageFull("The disk is full.")
        let guide = GuideModel(provider: script.provider)
        await guide.load(at: Self.now, calendar: Self.utc)
        await guide.record(show, on: Self.channel)
        #expect(guide.problem?.title == "Recording Storage Is Full")
        #expect(guide.problem?.message == "The disk is full.")
        #expect(!guide.isSending)
    }
}
