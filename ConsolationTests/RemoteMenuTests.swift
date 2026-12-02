//
//  RemoteMenuTests.swift
//  ConsolationTests
//
//  Apple TV's long-press menu: which rows show for what plays, and in which order; the Record chooser's rows.
//

import Testing
@testable import Consolation

struct RemoteMenuTests {
    @Test func aPlainStreamOffersOnlyTheRowsThatAlwaysShow() {
        #expect(RemoteMenuState().rows == [.mute, .stop, .showStats])
        #expect(RemoteMenuState(isMuted: true, statsAreShown: true).rows == [.unmute, .stop, .hideStats])
    }

    @Test func everyRowShowsInTheMenusOrder() {
        let state = RemoteMenuState(logoWatchIsMuting: true, hasLogoWatch: true, isMultiView: true,
                                    captionsAreOn: true, isMuted: false, canRecord: true,
                                    hasRecording: false, statsAreShown: false)
        #expect(state.rows == [.unmuteLogoWatch, .editLogoWatch, .editMultiView, .exitMultiView, .disableCaptions,
                               .mute, .stop, .record, .showStats])
    }

    @Test func eachRowShowsOnlyWhenItApplies() {
        #expect(RemoteMenuState(logoWatchIsMuting: true).rows.first == .unmuteLogoWatch)
        // A saved watch that isn't muting can be edited, with nothing to unmute.
        #expect(RemoteMenuState(hasLogoWatch: true).rows == [.editLogoWatch, .mute, .stop, .showStats])
        #expect(RemoteMenuState(isMultiView: true).rows == [.editMultiView, .exitMultiView, .mute, .stop, .showStats])
        // Pause When Not in Focus: a multi-view tile that isn't live, and only there.
        #expect(RemoteMenuState(isMultiView: true, canPauseOutOfFocus: true).rows
                == [.editMultiView, .pauseOutOfFocus, .exitMultiView, .mute, .stop, .showStats])
        #expect(RemoteMenuState(isMultiView: true, canPauseOutOfFocus: true, pausesOutOfFocus: true).rows
                == [.editMultiView, .keepPlaying, .exitMultiView, .mute, .stop, .showStats])
        #expect(RemoteMenuState(canPauseOutOfFocus: true).rows == [.mute, .stop, .showStats])
        #expect(RemoteMenuState(captionsAreOn: true).rows == [.disableCaptions, .mute, .stop, .showStats])
        #expect(RemoteMenuState(canRecord: true).rows == [.mute, .stop, .record, .showStats])
        #expect(RemoteMenuState(canRecord: true, hasRecording: true).rows == [.mute, .stop, .recording, .showStats])
        // A recording the DVR no longer offers (nothing to record) has no row.
        #expect(RemoteMenuState(hasRecording: true).rows == [.mute, .stop, .showStats])
    }

    @Test func rowsAreTitledApart() {
        let titles = RemoteMenuRow.allCases.map(\.title)
        #expect(Set(titles).count == titles.count)
        #expect(RemoteMenuRow.stop.title == "Stop Playback")
        let choices = RemoteRecordRow.allCases.map(\.title)
        #expect(Set(choices).count == choices.count)
    }

    @Test func theRecordChooserFollowsTheRecordMenu() {
        #expect(RemoteRecordRow.rows(status: .none, canRecordProgram: true, canRecordSeries: true,
                                     offersServerStream: false) == [.fromStart, .fromNow, .series])
        #expect(RemoteRecordRow.rows(status: .none, canRecordProgram: false, canRecordSeries: false,
                                     offersServerStream: true) == [.fromNow])
        #expect(RemoteRecordRow.rows(status: .scheduled, canRecordProgram: true, canRecordSeries: true,
                                     offersServerStream: true) == [.cancel, .extend])
        #expect(RemoteRecordRow.rows(status: .recording, canRecordProgram: true, canRecordSeries: true,
                                     offersServerStream: false) == [.stop, .extend])
        #expect(RemoteRecordRow.rows(status: .recording, canRecordProgram: true, canRecordSeries: true,
                                     offersServerStream: true) == [.stop, .extend, .serverStream])
    }
}
