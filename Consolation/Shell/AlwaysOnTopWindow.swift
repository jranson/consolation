//
//  AlwaysOnTopWindow.swift
//  Consolation
//
//  macOS: View › Always on Top. The window floats above other apps' windows while the setting is on and returns to
//  the normal level when it is turned off, whichever pane is on screen.
//

#if os(macOS)
import AppKit
import SwiftUI

extension View {
    /// Keeps this view's window at the level the Always on Top setting asks for.
    func alwaysOnTopWindow() -> some View {
        modifier(AlwaysOnTopWindowModifier())
    }
}

private struct AlwaysOnTopWindowModifier: ViewModifier {
    @AppStorage(ViewerWindowUserDefaults.isAlwaysOnTopKey) private var isAlwaysOnTop = false
    @State private var window: NSWindow?

    func body(content: Content) -> some View {
        content
            .background(WindowReader(window: $window))
            .onChange(of: window) { apply() }
            .onChange(of: isAlwaysOnTop) { apply() }
    }

    private func apply() {
        window?.level = isAlwaysOnTop ? .floating : .normal
    }
}

/// Finds the window a view is in.
private struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        ReaderView { window = $0 }
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ReaderView: NSView {
        let onWindow: (NSWindow?) -> Void

        init(onWindow: @escaping (NSWindow?) -> Void) {
            self.onWindow = onWindow
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = window
            Task { @MainActor in onWindow(window) }
        }
    }
}
#endif
