//
//  TileInput_tvOS.swift
//  PlayerKit
//
//  Siri Remote input for multi-view. Each tile is a focusable button that draws nothing: on a real Siri Remote a
//  focusable view with a tap gesture misses Select clicks, while a button's primary action always gets them. In the
//  grid the focus engine moves between the tile buttons and the session follows; while a tile is in front the others
//  are disabled, so focus can't wander behind it, and ← → cycle the front tile and ↑ returns to the grid. Back pops the
//  innermost layer, then leaves.
//
//  A long press of Select opens the tile's context menu: the host's (`MultiViewInputHandlers.tileMenu`), or the
//  arrangement panel and Exit Multi-view. It is SwiftUI's own context menu, so the long press is not also a Select.
//  (A UIKit long-press recognizer on the window, used before, never saw the press: not on a real Siri Remote, and
//  not in the simulator, where the press went on to act as Select.)
//

#if os(tvOS)
import SwiftUI

extension View {
    func tileInput<Item>(_ input: TileInputContext<Item>, tile: TileID, isActive: Bool,
                         isForeground: Bool) -> some View {
        Button {
            guard isActive else { return }
            if input.session.select(tile) == .showControls { input.handlers.showControls(tile) }
        } label: {
            self
        }
        .buttonStyle(TileButtonStyle())
        .focusEffectDisabled()
        .disabled(!isActive)
        .focused(input.focusedTile, equals: tile)
        .contextMenu {
            if isActive {
                if let menu = input.handlers.tileMenu {
                    menu(tile)
                } else {
                    Button("Arrange Multi-view…") { input.handlers.openArrangement(input.session) }
                    Button("Exit Multi-view") { input.session.exitMultiView(keeping: tile) }
                }
            }
        }
        .accessibilityIdentifier("multiview.tile")
    }

    func multiViewInput<Item>(_ input: TileInputContext<Item>, isActive: Bool) -> some View {
        modifier(RemoteMultiViewInput(session: input.session, isActive: isActive, handlers: input.handlers,
                                      focusedTile: input.focusedTile))
    }
}

private struct RemoteMultiViewInput<Item: Hashable & Sendable>: ViewModifier {
    let session: MultiViewSession<Item>
    let isActive: Bool
    let handlers: MultiViewInputHandlers
    let focusedTile: FocusState<TileID?>.Binding

    func body(content: Content) -> some View {
        content
            // In the grid the focus engine moves between tiles: a move handler there (even one that ignores the
            // move) would swallow every d-pad press, so there is none. Only the front tile handles directions.
            .onMoveCommand(perform: frontMoveHandler)
            .onExitCommand {
                guard isActive else { return }
                if !session.back() { handlers.leavePlayer() }
            }
            .onPlayPauseCommand {
                guard isActive else { return }
                handlers.playPause?()
            }
            .onChange(of: focusedTile.wrappedValue) { _, tile in
                if let tile, isActive { session.focus(tile: tile) }
            }
            .onChange(of: session.state?.focusedTile) { _, tile in
                // Keep remote focus on the session's tile (a cycle in front, a removal), once the player has focus.
                if isActive, focusedTile.wrappedValue != nil, let tile { focusedTile.wrappedValue = tile }
            }
            .onChange(of: session.focusRequest) {
                if isActive, let tile = session.state?.focusedTile { focusedTile.wrappedValue = tile }
            }
            .onChange(of: isActive, initial: true) { _, active in
                // Multi-view began (or a panel closed): focus the session's tile.
                if active, let tile = session.state?.focusedTile { focusedTile.wrappedValue = tile }
            }
    }
}

extension RemoteMultiViewInput {
    /// The move handler while a tile is in front, else none (the focus engine moves between grid tiles).
    private var frontMoveHandler: ((MoveCommandDirection) -> Void)? {
        guard isActive, session.mode?.foregroundTile != nil else { return nil }
        return { moveInFront($0) }
    }

    private func moveInFront(_ direction: MoveCommandDirection) {
        guard let direction = TileDirection(direction) else { return }
        session.focus(direction)
    }
}

extension TileDirection {
    init?(_ direction: MoveCommandDirection) {
        switch direction {
        case .up: self = .upward
        case .down: self = .downward
        case .left: self = .leftward
        case .right: self = .rightward
        @unknown default: return nil
        }
    }
}

/// A button that draws only its label; the tile draws its own focus ring.
private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
#endif
