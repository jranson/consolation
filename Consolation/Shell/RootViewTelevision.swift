//
//  RootViewTelevision.swift
//  Consolation
//
//  Apple TV's menu in the root view (TVShellMenu.swift draws it): when it is open, which item has focus, choosing an
//  item, and where focus starts at launch. Back in a pane opens the menu; Back in the open menu is left to the
//  system, which leaves the app.
//

import SwiftUI

extension RootView {
    /// Apple TV uses the collapsible menu instead of the pill.
    var isTelevisionMenu: Bool {
        #if os(tvOS)
        true
        #else
        false
        #endif
    }

    /// Apple TV: the menu is open (it has focus, or Back asked for it and it is appearing). The content takes no
    /// focus meanwhile. Always false elsewhere.
    var isMenuOpen: Bool {
        #if os(tvOS)
        !menuClosing && (pillFocus != nil || pillSummoned)
        #else
        false
        #endif
    }
}

#if os(tvOS)
extension RootView {
    /// The collapsed header in a pane (nothing in the player), or the open menu over the dimmed content with the time
    /// in the upper right.
    @ViewBuilder func televisionMenu(inPlayer: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if isMenuOpen {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
                TVMenu(items: shell.visibleItems, selection: shell.selection, title: shell.title(for:),
                       image: shell.systemImage(for:),
                       badged: session.isActive ? [.nowPlaying] : [], focus: $pillFocus, onChoose: choose)
                    .padding(.leading, Self.tvPillInset)
                    .focusSection()
                    .onAppear {
                        Task { @MainActor in pillFocus = shell.selection }
                    }
                    // Appears with a fade, but leaves at once: see `menuClosing`.
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
                TVMenuClock()
                    .padding(.trailing, Self.tvPillInset)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            } else if !inPlayer {
                ZStack {
                    TVMenuHeader(selection: shell.selection, title: shell.title(for: shell.selection),
                                 systemImage: shell.systemImage(for: shell.selection))
                        .padding(.leading, Self.tvPillInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let title = shell.televisionPaneTitle {
                        Text(title)
                            .font(.title3.bold())
                            .lineLimit(1)
                            .frame(maxWidth: 1100)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("pane.title")
                    }
                }
                .transition(.opacity)
            }
            // While something plays, focus in a pane on something that would play: a long press adds it as a tile.
            if showsMultiViewHint(inPlayer: inPlayer) {
                MultiViewHintPill(isMultiView: session.isMultiView)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity)
            }
            // Where the time shows with the menu open: a run of left and right jumps in the player.
            if !isMenuOpen, inPlayer, let jump = session.jumps.current {
                JumpPill(jump: jump)
                    .padding(.trailing, Self.tvPillInset)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.opacity)
            } else if !isMenuOpen, inPlayer {
                // Logo Watch reading pictures, or holding the sound off.
                LogoWatchPill()
                    .padding(.trailing, Self.tvPillInset)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea(.container, edges: .horizontal)
        .animation(.smooth(duration: 0.25), value: isMenuOpen)
        .animation(.smooth(duration: 0.25), value: session.jumps.current == nil)
        .animation(.smooth(duration: 0.25), value: showsMultiViewHint(inPlayer: inPlayer))
    }

    /// The multi-view hint shows in a pane (not the player, not with the menu open) while something plays and focus
    /// is on something that would play.
    func showsMultiViewHint(inPlayer: Bool) -> Bool {
        !isMenuOpen && !inPlayer && session.isActive && shell.focusIsOnPlayable
    }

    /// Select in the open menu: switch to `item` and close the menu, moving focus into the pane. A pane with nothing
    /// to focus keeps the menu open (focus has nowhere else to go).
    func choose(_ item: ShellItem) {
        withAnimation(.smooth(duration: 0.3)) { shell.selection = item }
        guard paneTakesFocus(item) else {
            pillFocus = item
            // Live TV before its channels load: the menu closes once they do (`closeMenuIfPaneIsReady()`).
            menuAwaitsPane = true
            return
        }
        menuAwaitsPane = false
        menuClosing = true
        pillSummoned = false
        pillFocus = nil
        Task { @MainActor in
            // The new pane takes focus once it is on screen.
            try? await Task.sleep(for: .milliseconds(150))
            shell.focusContent()
            await openMenuIfFocusIsLost()
        }
    }

    /// Whether the pane for `item` has something that takes focus.
    func paneTakesFocus(_ item: ShellItem) -> Bool {
        switch item {
        // Apple TV has no Capture Card pane; it shows Home if ever selected.
        case .home, .quickPlay, .library, .libraryServer, .settings, .captureCard: true
        case .liveTV: !liveTV.visibleChannels.isEmpty
        case .nowPlaying: session.isActive
        }
    }

    /// Opens the menu when the pane on screen has nothing to take focus and the menu isn't open.
    func openMenuIfStranded() {
        guard !isMenuOpen, !paneTakesFocus(shell.selection) else { return }
        shell.focusPill()
        menuAwaitsPane = true
    }

    /// The menu is open only because the selected pane had nothing to focus, focus is still on that pane's item,
    /// and now the pane has something: close the menu into the pane, as Select on the item would.
    func closeMenuIfPaneIsReady() {
        guard ShellModel.closesMenuForReadyPane(awaitsPane: menuAwaitsPane, isMenuOpen: isMenuOpen,
                                                focused: pillFocus, selection: shell.selection,
                                                paneTakesFocus: paneTakesFocus(shell.selection)) else { return }
        choose(shell.selection)
    }

    /// The safety net under `paneTakesFocus`: once focus has had time to settle, if nothing in the app has it (a
    /// pane showing nothing to select), opens the menu. With nothing focused, Back would leave the app, and coming
    /// back would land on the same screen, with no way out.
    func openMenuIfFocusIsLost() async {
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled, scenePhase == .active, !isMenuOpen, !TVFocusCheck.appHasFocus else { return }
        shell.focusPill()
        menuAwaitsPane = true
    }

    /// At launch focus goes into the restored pane, or into the menu when the pane has nothing to focus.
    func focusAtLaunch() async {
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled, !isMenuOpen else { return }
        if paneTakesFocus(shell.selection) {
            shell.focusContent()
            await openMenuIfFocusIsLost()
        } else {
            shell.focusPill()
            menuAwaitsPane = true
        }
    }
}
#endif
