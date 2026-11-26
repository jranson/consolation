//
//  ChannelBanner.swift
//  Consolation
//
//  The banner over the player after a channel change: the channel, the program on it when a server's guide knows it,
//  and a red dot while a server's DVR records it. It hides on its own and takes no clicks or focus; recording is
//  started from the controls' Record menu.
//

import MediaSourceKit
import SwiftUI

struct ChannelBanner: View {
    @Environment(RecordingController.self) private var recorder
    @Environment(PlayingProgram.self) private var playing
    let channel: LiveChannel

    var body: some View {
        HStack(spacing: 14) {
            Text(channel.guideNumber).font(.title.monospacedDigit().bold())
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let symbol = channel.favorite.systemImage {
                Image(systemName: symbol).foregroundStyle(.pink)
            }
            Spacer(minLength: 0)
            if recorder.isRecording {
                Label("REC", systemImage: "circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.red)
                    .accessibilityLabel("Recording")
                    .accessibilityIdentifier("player.banner.recording")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: 420)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .padding(.top, 24)
        .allowsHitTesting(false)
    }

    /// The program on screen, when the stream, the guide or a server that carries the channel knows it; otherwise
    /// "HD · Live".
    private var detail: String {
        if let title = playing.title(for: .channel(channel)) { return title }
        return channel.isHD ? String(localized: "HD · Live") : String(localized: "Live")
    }
}
