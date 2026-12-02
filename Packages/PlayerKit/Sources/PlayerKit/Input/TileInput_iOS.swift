//
//  TileInput_iOS.swift
//  PlayerKit
//
//  Touch input for multi-view on iPhone and iPad: a tap brings a grid tile forward (or shows the controls in front); a
//  tap with two fingers makes a grid tile the active one (the white border and the audio) and keeps the grid; a swipe
//  left or right on the front tile brings the next or previous one forward; a swipe up or a pinch in on it returns to
//  the grid, like Up on the Siri Remote and the keyboard (down is left free); a long press opens the arrangement panel.
//  A hardware keyboard works as on the Mac (`TileKeyboardInput`).
//

#if os(iOS)
import SwiftUI
import UIKit

extension View {
    func tileInput<Item>(_ input: TileInputContext<Item>, tile: TileID, isActive: Bool,
                         isForeground: Bool) -> some View {
        modifier(TouchTileInput(session: input.session, tile: tile, isActive: isActive, isForeground: isForeground,
                                handlers: input.handlers, containerFocused: input.containerFocused))
    }

    func multiViewInput<Item>(_ input: TileInputContext<Item>, isActive: Bool) -> some View {
        modifier(TileKeyboardInput(input: input, isActive: isActive))
    }
}

private struct TouchTileInput<Item: Hashable & Sendable>: ViewModifier {
    let session: MultiViewSession<Item>
    let tile: TileID
    let isActive: Bool
    let isForeground: Bool
    let handlers: MultiViewInputHandlers
    let containerFocused: FocusState<Bool>.Binding

    /// A swipe this far (points) on the front tile: up returns to the grid, left and right change the tile.
    private static var swipeDistance: CGFloat { 60 }
    /// A pinch to this scale or smaller on the front tile returns to the grid.
    private static var pinchScale: CGFloat { 0.85 }

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture {
                guard isActive else { return }
                if session.select(tile) == .showControls { handlers.showControls(tile) }
            }
            .gesture(TwoFingerTap(isEnabled: isActive && !isForeground) {
                // The border shows while the player has focus.
                containerFocused.wrappedValue = true
                session.activate(tile: tile)
            })
            .onLongPressGesture(minimumDuration: 0.5) {
                guard isActive else { return }
                handlers.openArrangement(session)
            }
            .gesture(
                DragGesture(minimumDistance: 24).onEnded { value in
                    guard isActive, isForeground else { return }
                    let rise = -value.translation.height
                    let slide = value.translation.width
                    if abs(slide) > Self.swipeDistance, abs(slide) > abs(rise) {
                        session.cycleForeground(forward: slide < 0)
                    } else if rise > Self.swipeDistance, rise > abs(slide) {
                        _ = session.back()
                    }
                },
                including: isActive && isForeground ? .all : .subviews
            )
            .simultaneousGesture(
                MagnifyGesture().onEnded { value in
                    guard isActive, isForeground, value.magnification < Self.pinchScale else { return }
                    _ = session.back()
                },
                including: isActive && isForeground ? .all : .subviews
            )
    }
}

/// A tap with two fingers (SwiftUI's own tap takes one).
private struct TwoFingerTap: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let onTap: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer()
        recognizer.numberOfTouchesRequired = 2
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UITapGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) {
        onTap()
    }
}
#endif
