//
//  MultiViewHint.swift
//  Consolation
//
//  Apple TV's multi-view hint: while something plays and focus in a pane is on something that would play (a Home
//  card, a Live TV channel, a Quick Play history entry, a library video), a capsule at the bottom center says a long
//  press of the clickpad's center adds it as a tile (the long-press menu leads with Add to Multi-view). Panes report
//  that focus with `reportsPlayableFocus(_:in:)`; the root view draws the pill (RootViewTelevision.swift).
//

import SwiftUI

/// "Long Press the Center Button to Start Multi-View" (one stream plays), or "… to Add to Multi-View" (several).
struct MultiViewHintPill: View {
    let isMultiView: Bool

    var body: some View {
        CornerPill(text: Text(isMultiView ? "Long Press the Center Button to Add to Multi-View"
                                          : "Long Press the Center Button to Start Multi-View"),
                   identifier: "multiview.hint")
    }
}

extension View {
    /// Tells the window's shell whether focus in `pane` is on something that would play, for the multi-view hint.
    /// Leaving the pane clears it.
    func reportsPlayableFocus(_ isPlayable: Bool, in pane: ShellItem) -> some View {
        modifier(PlayableFocusReporter(isPlayable: isPlayable, pane: pane))
    }
}

private struct PlayableFocusReporter: ViewModifier {
    let isPlayable: Bool
    let pane: ShellItem
    @Environment(ShellModel.self) private var shell

    func body(content: Content) -> some View {
        content
            .onChange(of: isPlayable, initial: true) { _, playable in shell.setPlayableFocus(playable, in: pane) }
            .onDisappear { shell.setPlayableFocus(false, in: pane) }
    }
}

extension ShellModel {
    /// Whether the multi-view hint's condition holds in the pane on screen: focus there is on something that plays.
    var focusIsOnPlayable: Bool { playableFocusPane == selection }

    /// A pane's report. Only the pane that set it can clear it, so a pane leaving late never hides the next one's.
    func setPlayableFocus(_ isPlayable: Bool, in pane: ShellItem) {
        if isPlayable {
            playableFocusPane = pane
        } else if playableFocusPane == pane {
            playableFocusPane = nil
        }
    }
}
