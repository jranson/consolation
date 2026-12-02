//
//  RemoteMenuItems.swift
//  Consolation
//
//  Apple TV: the long-press menu on the video and on multi-view's tiles (`RemoteMenu.swift` says what it holds). It
//  is SwiftUI's own context menu on the focused button, so the long press is not also a Select, focus goes into the
//  menu and comes back, and Back closes it. Record opens a chooser once the menu has closed. Elsewhere this does
//  nothing.
//

import MediaSourceKit
import PlaybackKit
import PlayerKit
import SwiftUI

extension View {
    /// Apple TV: the long-press menu, on the video's button.
    func remoteMenu() -> some View {
        #if os(tvOS)
        modifier(RemoteMenuModifier())
        #else
        self
        #endif
    }

    /// Apple TV: the chooser the menu's Record opens, on something that stays on screen in the player.
    func recordChoices() -> some View {
        #if os(tvOS)
        modifier(RecordChoicesModifier())
        #else
        self
        #endif
    }
}

#if os(tvOS)
/// The menu for the target tile: what its rows depend on, the rows as buttons, and what each does. The view that
/// owns the context menu makes one, so the menu's content needs no environment of its own.
struct RemoteMenu {
    let session: PlayerSession
    let logoWatch: LogoWatchController
    let recorder: RecordingController
    let statsAreShown: Bool

    /// The context menu closes before a chooser opens over the player.
    static let menuClose: Duration = .milliseconds(350)

    var state: RemoteMenuState {
        RemoteMenuState(logoWatchIsMuting: logoWatch.isMuting,
                        hasLogoWatch: logoWatch.canDetect && logoWatch.hasSavedWatch,
                        isMultiView: session.isMultiView,
                        canPauseOutOfFocus: session.targetTile.map(session.multiView.canPauseWhenInactive) ?? false,
                        pausesOutOfFocus: session.targetTile?.pausesWhenInactive ?? false,
                        captionsAreOn: session.captionsAreOn,
                        isMuted: session.engine?.isMuted ?? false,
                        canRecord: recorder.options != nil,
                        hasRecording: recorder.recording != nil,
                        statsAreShown: statsAreShown)
    }

    @ViewBuilder var items: some View {
        if session.isActive {
            ForEach(state.rows, id: \.self) { row in
                Button(row.title, systemImage: row.systemImage) { perform(row) }
            }
        }
    }

    func perform(_ row: RemoteMenuRow) {
        switch row {
        case .unmuteLogoWatch:
            _ = logoWatch.overrideMute()
        case .editLogoWatch:
            logoWatch.edit()
        case .editMultiView:
            session.hideControls()
            session.multiView.present(.arrangement)
        case .pauseOutOfFocus, .keepPlaying:
            guard let tile = session.targetTile else { return }
            session.multiView.setPausesWhenInactive(row == .pauseOutOfFocus, for: tile.id)
        case .exitMultiView:
            session.exitMultiView()
        case .disableCaptions:
            session.disableCaptions()
        case .mute, .unmute:
            // The user's own mute; Logo Watch's has its own row.
            session.engine?.isMuted.toggle()
        case .stop:
            session.stop()
        case .record, .recording:
            Task {
                try? await Task.sleep(for: Self.menuClose)
                recorder.choosesFromMenu = true
            }
        case .showStats, .hideStats:
            VideoStatsUserDefaults.toggleShown()
        }
    }
}

private struct RemoteMenuModifier: ViewModifier {
    @Environment(PlayerSession.self) private var session
    @Environment(LogoWatchController.self) private var logoWatch
    @Environment(RecordingController.self) private var recorder
    /// The same setting as the capture viewer's Video Stats.
    @AppStorage(VideoStatsUserDefaults.showStatsKey) private var showVideoStats = false

    func body(content: Content) -> some View {
        content.contextMenu {
            RemoteMenu(session: session, logoWatch: logoWatch, recorder: recorder,
                       statsAreShown: showVideoStats).items
        }
    }
}

/// "Record from the Start", "Record from Now" and the rest, under the program's title.
private struct RecordChoicesModifier: ViewModifier {
    @Environment(PlayerSession.self) private var session
    @Environment(RecordingController.self) private var recorder

    private var rows: [RemoteRecordRow] {
        guard let options = recorder.options else { return [] }
        let status: RemoteRecordRow.Status = switch recorder.recording?.state {
        case nil: .none
        case .scheduled: .scheduled
        default: .recording
        }
        return RemoteRecordRow.rows(status: status, canRecordProgram: options.canRecordProgram,
                                    canRecordSeries: options.canRecordSeries,
                                    offersServerStream: recorder.isTunerChannel && recorder.isRecording)
    }

    func body(content: Content) -> some View {
        @Bindable var recorder = recorder
        content
            .confirmationDialog(recorder.options?.program.fullTitle ?? String(localized: "Record"),
                                isPresented: $recorder.choosesFromMenu, titleVisibility: .visible) {
                ForEach(rows, id: \.self) { row in
                    Button(row.title, role: row == .stop || row == .cancel ? .destructive : nil) { choose(row) }
                }
                Button("Cancel", role: .cancel) {}
            }
            // Nothing to choose from any more (playback stopped, the program ended).
            .onChange(of: recorder.options == nil) { _, gone in
                if gone { recorder.choosesFromMenu = false }
            }
    }

    private func choose(_ row: RemoteRecordRow) {
        Task {
            switch row {
            case .fromStart: await recorder.record(from: .programStart)
            case .fromNow: await recorder.record(from: .now)
            case .series: await recorder.recordSeries()
            case .stop, .cancel: await recorder.stop()
            case .extend: await recorder.extend()
            case .serverStream: await session.switchToServerStream(recorder)
            }
        }
    }
}
#endif
