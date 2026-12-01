//
//  ParkedPointer.swift
//  Consolation
//
//  Mac: the pointer hides while it rests over the video, as the controls do, and comes back with its next move
//  (AppKit shows it again by itself). It hides only over the view, in the active app, and never while disabled
//  (nothing plays, or Logo Watch's box is being drawn).
//

#if os(macOS)
import AppKit
import SwiftUI

extension View {
    /// Hides the pointer once it has rested over this view for the controls' auto-hide time, while `isEnabled`.
    func hidesParkedPointer(isEnabled: Bool) -> some View {
        modifier(ParkedPointerHider(isEnabled: isEnabled))
    }
}

private struct ParkedPointerHider: ViewModifier {
    let isEnabled: Bool
    @State private var isInside = false
    @State private var parkTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    isInside = true
                    schedule()
                case .ended:
                    isInside = false
                    cancel()
                }
            }
            .onChange(of: isEnabled) { _, enabled in
                if enabled { schedule() } else { cancel() }
            }
            .onDisappear(perform: cancel)
    }

    private func schedule() {
        cancel()
        guard isEnabled, isInside else { return }
        parkTask = Task {
            try? await Task.sleep(for: PlayerSession.chromeAutoHide)
            guard !Task.isCancelled, isEnabled, isInside, NSApp.isActive else { return }
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    private func cancel() {
        parkTask?.cancel()
        parkTask = nil
    }
}
#endif
