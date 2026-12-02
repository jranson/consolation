//
//  PlayerMoreMenu.swift
//  Consolation
//
//  The controls' "More" (…) menu. Each section sits behind a row of its own, so the menu stays short: Subtitles (or
//  Captions), Audio, Logo Watch, and Multi-view while several streams play; then Picture in Picture, Restore
//  Multi-view and the technical stats. A section's row opens a submenu: Apple TV shows it in the menu's place, the
//  others fly it out.
//

import PlaybackKit
import PlayerKit
import SwiftUI

/// Equatable (it has no inputs), so the controls' twice-a-second timeline doesn't rebuild it: a rebuilt menu
/// flickers while it is open. What it reads (the session, the engine, Logo Watch) still updates it.
struct PlayerMoreMenu: View, Equatable {
    nonisolated static func == (lhs: PlayerMoreMenu, rhs: PlayerMoreMenu) -> Bool { true }

    @Environment(PlayerSession.self) private var session
    @Environment(PlaybackPreferences.self) private var preferences
    @Environment(LogoWatchController.self) private var logoWatch
    /// The same setting as the capture viewer's Video Stats.
    @AppStorage(VideoStatsUserDefaults.showStatsKey) private var showVideoStats = false

    var body: some View {
        Menu {
            captionItems
            audioTrackItems
            logoWatchItems
            multiViewItems
            Section {
                if session.canPictureInPicture {
                    Button(session.isPictureInPictureActive ? "Exit Picture in Picture" : "Picture in Picture",
                           systemImage: session.isPictureInPictureActive ? "pip.exit" : "pip.enter") {
                        session.togglePictureInPicture()
                    }
                }
                if !session.isMultiView, session.multiViewSnapshot != nil {
                    Button("Restore Multi-view", systemImage: "square.grid.2x2.fill") { session.restoreMultiView() }
                }
                Button(showVideoStats ? "Hide Stats" : "Show Stats", systemImage: "chart.bar.xaxis") {
                    showVideoStats.toggle()
                }
            }
            .keepsControlsWhileOpen(session)
        } label: {
            PlayerControlIcon(systemName: "ellipsis.circle")
        }
        .playerControlStyle()
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More")
        .accessibilityIdentifier("player.more")
    }

    /// Live MPEG-TS: Off or one of the caption services the stream has carried (CC1–CC4). AVPlayer content: Off or
    /// one of its subtitle renditions, drawn by the system in the user's caption style.
    @ViewBuilder private var captionItems: some View {
        if let subtitles = session.engine as? any SubtitleSelecting, !subtitles.subtitleOptions.isEmpty {
            section("Subtitles", systemImage: "captions.bubble") {
                check("Off", subtitles.selectedSubtitleID == nil) { subtitles.selectSubtitle(id: nil) }
                ForEach(subtitles.subtitleOptions) { option in
                    let name = option.isClosedCaptions ? "\(option.displayName) (CC)" : option.displayName
                    check(name, subtitles.selectedSubtitleID == option.id) { subtitles.selectSubtitle(id: option.id) }
                }
            }
        } else if let captions = session.engine as? any CaptionProviding, !captions.availableCaptionServices.isEmpty {
            section("Captions", systemImage: "captions.bubble") {
                check("Off", !preferences.captionsEnabled) { preferences.captionsEnabled = false }
                ForEach(captions.availableCaptionServices, id: \.self) { service in
                    let selected = preferences.captionsEnabled && captions.captionService == service
                    check("\(service)".uppercased(), selected) {
                        captions.selectCaptionService(service)
                        preferences.captionsEnabled = true
                    }
                }
            }
        }
    }

    /// For example English 5.1 or the Spanish 2.0 second audio program.
    @ViewBuilder private var audioTrackItems: some View {
        if let selector = session.engine as? any AudioTrackSelecting, selector.audioTracks.count > 1 {
            section("Audio", systemImage: "waveform") {
                ForEach(selector.audioTracks) { track in
                    check(track.displayName, track.id == selector.selectedAudioTrackID) {
                        selector.selectAudioTrack(id: track.id)
                    }
                }
            }
        }
    }

    /// Finding logos to mute by (or marking one by hand), and changing a watch already set up, turning it off or
    /// back on (its logos are kept), or removing it and its logos to start over.
    @ViewBuilder private var logoWatchItems: some View {
        if logoWatch.canDetect {
            section("Logo Watch", systemImage: "viewfinder") {
                Button("Auto-detect Logos for Muting", systemImage: "viewfinder") {
                    session.hideControls()
                    logoWatch.detect()
                }
                .accessibilityIdentifier("player.logoWatch.detect")
                Button("Mark a Logo by Hand", systemImage: "crop") {
                    session.hideControls()
                    logoWatch.drawBox()
                }
                .accessibilityIdentifier("player.logoWatch.drawBox")
                if logoWatch.hasSavedWatch {
                    Button("Edit Logo Watch", systemImage: "slider.horizontal.3") {
                        session.hideControls()
                        logoWatch.edit()
                    }
                    .accessibilityIdentifier("player.logoWatch.edit")
                    Button(logoWatch.isEnabled ? "Turn Off Logo Watch" : "Turn On Logo Watch",
                           systemImage: logoWatch.isEnabled ? "speaker.wave.2" : "speaker.slash") {
                        logoWatch.setEnabled(!logoWatch.isEnabled)
                    }
                    .accessibilityIdentifier("player.logoWatch.toggle")
                    Button("Remove Logo Watch", systemImage: "trash", role: .destructive) {
                        logoWatch.removeWatch()
                    }
                    .accessibilityIdentifier("player.logoWatch.remove")
                }
            }
        }
    }

    /// The arrangement panel (Add Tile, Replace, Move, Remove), whether the target tile pauses when not in focus
    /// (a movie beside a live event), and leaving multi-view for the target tile alone.
    @ViewBuilder private var multiViewItems: some View {
        if session.isMultiView {
            section("Multi-view", systemImage: "square.grid.2x2") {
                Button("Edit Multi-view", systemImage: "square.grid.2x2") {
                    session.hideControls()
                    session.multiView.present(.arrangement)
                }
                .accessibilityIdentifier("player.arrange")
                if let tile = session.targetTile, session.multiView.canPauseWhenInactive(tile) {
                    AutoPauseToggle(session: session.multiView, tile: tile)
                }
                Button("Exit Multi-view", systemImage: "rectangle.inset.filled") { session.exitMultiView() }
            }
        }
    }

    /// A section behind a row of its own.
    private func section(_ title: LocalizedStringKey, systemImage: String,
                         @ViewBuilder content: () -> some View) -> some View {
        Menu(content: content) { Label(title, systemImage: systemImage) }
    }

    private func check(_ title: String, _ isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isSelected { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}
