//
//  PlayerStateOverlay.swift
//  Consolation
//
//  What the player draws over the video for the engine's state: buffering, a failure with Retry, the released tuner.
//

import PlaybackKit
import SwiftUI

/// Buffering, failure and "tuner released" overlays, driven by the engine's real state.
struct PlayerStateOverlay: View {
    let engine: any PlaybackEngine
    let tunerReleased: Bool

    var body: some View {
        if tunerReleased {
            PlayerMessage(systemImage: "pause.circle", title: "Paused. The tuner was released.",
                          detail: "Press Play to tune again.")
        } else {
            switch engine.state {
            case .connecting, .buffering:
                ProgressView().controlSize(.large).tint(.white)
            case .failed(let error):
                PlayerErrorCard(error: error)
            default:
                EmptyView()
            }
        }
    }
}

struct PlayerMessage: View {
    let systemImage: String
    let title: String
    var detail: String?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage).font(.system(size: 44))
            Text(title).font(.title2.bold())
            if let detail, !detail.isEmpty {
                Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: 520)
    }
}

/// A failure with Retry and Copy Details (domain and code, never a URL's query string).
struct PlayerErrorCard: View {
    @Environment(PlayerSession.self) private var session
    let error: PlaybackError

    var body: some View {
        VStack(spacing: 14) {
            PlayerMessage(systemImage: "exclamationmark.triangle", title: error.title, detail: details)
            HStack(spacing: 12) {
                Button("Retry") { session.retry() }
                    .buttonStyle(.borderedProminent)
                #if !os(tvOS)
                Button("Copy Details") { copyDetails() }
                #endif
            }
        }
    }

    private var details: String {
        [error.detail, error.domain.map { "\($0) \(error.code ?? 0)" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    #if !os(tvOS)
    private func copyDetails() {
        Clipboard.copy([error.title, details, BuildInfo.copyableBlob].joined(separator: "\n"))
    }
    #endif
}
