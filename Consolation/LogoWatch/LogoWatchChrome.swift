//
//  LogoWatchChrome.swift
//  Consolation
//
//  Logo Watch over the player: a pill in the upper right while it reads pictures ("Detecting logos…") and while it
//  has the sound off ("Muted by Logo Watch"), and the picker's sheet once the detector is done. The box to draw
//  around a logo by hand is part of the window (`RootView`, LogoWatchFramer.swift). Apple TV draws the pill with
//  its menu, where the time shows (`RootViewTelevision`).
//

import SwiftUI

extension View {
    /// The Logo Watch pill (except on Apple TV) and its sheets.
    func logoWatch() -> some View {
        modifier(LogoWatchModifier())
    }
}

/// "Detecting logos… 40%" ("Learning the logo…" after a box drawn by hand) or "Muted by Logo Watch"; nothing otherwise.
struct LogoWatchPill: View {
    @Environment(LogoWatchController.self) private var logoWatch

    var body: some View {
        if case .detecting(let progress) = logoWatch.phase {
            let share = progress.formatted(.percent.precision(.fractionLength(0)))
            // A box drawn by hand: nothing is searched for, the logo in it is learned.
            CornerPill(text: logoWatch.isManual ? Text("Learning the logo… \(share)")
                       : Text("Detecting logos… \(share)"), identifier: "logoWatch.detecting")
        } else if logoWatch.isMuting {
            CornerPill(text: Text("\(Image(systemName: "speaker.slash.fill")) Muted by Logo Watch"),
                       identifier: "logoWatch.muted")
        }
    }
}

private struct LogoWatchModifier: ViewModifier {
    @Environment(LogoWatchController.self) private var logoWatch
    @Environment(PlayerSession.self) private var session

    private var isPillShown: Bool {
        if case .detecting = logoWatch.phase { return true }
        return logoWatch.isMuting
    }

    private var sheet: Binding<LogoWatchSheet?> {
        Binding {
            switch logoWatch.phase {
            case .choosing(let selection): .choices(selection)
            case .nothingFound: .nothingFound
            case .idle, .detecting, .framing: nil
            }
        } set: { shown in
            // Dismissed by a swipe, Esc or Back.
            if shown == nil, logoWatch.phase != .idle, !isDetecting, !isFraming { logoWatch.cancelDetection() }
        }
    }

    private var isFraming: Bool { logoWatch.phase == .framing }

    private var isDetecting: Bool {
        if case .detecting = logoWatch.phase { return true }
        return false
    }

    func body(content: Content) -> some View {
        content
            #if !os(tvOS)
            .overlay(alignment: .topTrailing) {
                // A run of jumps takes the corner while it shows.
                if isPillShown, session.jumps.current == nil {
                    LogoWatchPill()
                        .padding(24)
                        .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.25), value: isPillShown)
            #endif
            .sheet(item: sheet) { sheet in
                Group {
                    switch sheet {
                    case .choices(let selection): LogoWatchPicker(selection: selection)
                    case .nothingFound: LogoWatchNothingFound()
                    }
                }
                .environment(logoWatch)
            }
            // Stopping, or playing something else in the tile, ends a detection.
            .onChange(of: session.item) {
                if logoWatch.phase != .idle { logoWatch.cancelDetection() }
            }
    }
}

private enum LogoWatchSheet: Identifiable {
    case choices(LogoSelection)
    case nothingFound

    var id: String {
        switch self {
        case .choices(let selection): "choices:" + selection.choices.map(\.id.uuidString).joined(separator: ",")
        case .nothingFound: "nothingFound"
        }
    }
}
