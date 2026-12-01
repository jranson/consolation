//
//  LogoWatchFramer.swift
//  Consolation
//
//  "Mark a Logo by Hand": the picture that was playing, frozen, with a box to put around the logo, while the stream
//  goes on in the small player beside it. Two layers of the window, around the app's one video surface
//  (`RootView`): the backdrop under it (the frozen picture, dimmed outside the box) and the controls over it. The
//  surface shrinks to the mini player's size and keeps to a corner the box leaves free
//  (`LogoWatchController.pipFrame`), or hides when there is none.
//
//  With a pointer or a finger: drag the box to move it, a corner to change its size, or anywhere else to draw a new
//  one. On Apple TV the arrows move the box (held down, faster and faster), Select switches the arrows between
//  moving it and changing its size (about its middle, so it is centred on the logo first, by its dotted cross
//  hairs, and then sized once), Play/Pause uses the box and Back cancels; a `RemoteButtonPad` over everything
//  holds focus and reads the buttons. With a keyboard (Mac, iPad) the arrows move the box and, with Shift, change
//  its size, Return uses it and Esc cancels; the player gives up its keys meanwhile (`NowPlayingView`). Logo Watch
//  reads pictures meanwhile, so learning the logo is mostly done by the time the box is.
//

import SwiftUI

extension LogoWatchController {
    private var pictureSize: CGSize {
        framePicture.map { CGSize(width: $0.width, height: $0.height) } ?? CGSize(width: 16, height: 9)
    }

    /// Where the frozen picture sits in a window of `container`.
    func pictureFrame(in container: CGSize) -> CGRect {
        Self.fit(pictureSize, in: container)
    }

    /// The box in the window's points.
    func boxFrame(in container: CGSize) -> CGRect {
        let frame = pictureFrame(in: container)
        return CGRect(x: frame.minX + box.rect.minX * frame.width, y: frame.minY + box.rect.minY * frame.height,
                      width: box.rect.width * frame.width, height: box.rect.height * frame.height)
    }

    /// Where the small live picture goes while the box is drawn; nil when the box leaves it no room.
    func pipFrame(in container: CGSize, size: CGSize, inset: CGFloat, top: CGFloat) -> CGRect? {
        LogoBox.pipFrame(avoiding: boxFrame(in: container), in: container, size: size, inset: inset, top: top)
    }

    /// `size` scaled to fit inside `container`, centred.
    static func fit(_ size: CGSize, in container: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0, container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / size.width, container.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: (container.width - fitted.width) / 2, y: (container.height - fitted.height) / 2,
                      width: fitted.width, height: fitted.height)
    }
}

/// Under the video: the frozen picture, dimmed outside the box, and the box.
struct LogoWatchFramerBackdrop: View {
    @Environment(LogoWatchController.self) private var logoWatch
    #if !os(tvOS)
    @State private var drag: Drag?
    #endif

    var body: some View {
        GeometryReader { proxy in
            let frame = logoWatch.pictureFrame(in: proxy.size)
            let hole = logoWatch.boxFrame(in: proxy.size)
            ZStack(alignment: .topLeading) {
                Color.black
                picture
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                shade(around: hole, in: proxy.size)
                outline(hole)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            #if !os(tvOS)
            .contentShape(.rect)
            .gesture(dragGesture(in: frame))
            #endif
        }
        .ignoresSafeArea()
    }

    /// "move 0.760 0.700 0.180 0.200": what the arrows do, then the box's left, top, width and height.
    static func describe(_ rect: CGRect, mode: LogoBox.Mode) -> String {
        let numbers = [rect.minX, rect.minY, rect.width, rect.height].map { String(format: "%.3f", Double($0)) }
        return ([mode.rawValue] + numbers).joined(separator: " ")
    }

    @ViewBuilder private var picture: some View {
        if let image = logoWatch.framePicture {
            Image(decorative: image, scale: 1).resizable()
        } else {
            Color(white: 0.12)
        }
    }

    /// Everything but the box, dimmed.
    private func shade(around hole: CGRect, in size: CGSize) -> some View {
        Path { path in
            path.addRect(CGRect(origin: .zero, size: size))
            path.addRect(hole)
        }
        .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
        .allowsHitTesting(false)
    }

    private func outline(_ frame: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .strokeBorder(logoWatch.boxMode == .size ? Color.yellow : Color.white, lineWidth: Self.lineWidth)
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
            #if os(tvOS)
            // Dotted lines through the middle: with the logo centred on them first, sizing (which grows and
            // shrinks the box about its middle) fits it in one go.
            Path { path in
                path.move(to: CGPoint(x: frame.midX, y: frame.minY))
                path.addLine(to: CGPoint(x: frame.midX, y: frame.maxY))
                path.move(to: CGPoint(x: frame.minX, y: frame.midY))
                path.addLine(to: CGPoint(x: frame.maxX, y: frame.midY))
            }
            .stroke(logoWatch.boxMode == .size ? Color.yellow : Color.white,
                    style: StrokeStyle(lineWidth: 2, dash: [4, 6]))
            .opacity(0.8)
            #else
            ForEach([CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
                     CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY)],
                    id: \.debugDescription) { corner in
                Circle().fill(.white)
                    .frame(width: Self.handle, height: Self.handle)
                    .offset(x: corner.x - Self.handle / 2, y: corner.y - Self.handle / 2)
            }
            #endif
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("logoWatch.framer")
        .accessibilityLabel("Logo box")
        .accessibilityValue(Self.describe(logoWatch.box.rect, mode: logoWatch.boxMode))
    }

    #if os(tvOS)
    static let lineWidth: CGFloat = 4
    #else
    static let lineWidth: CGFloat = 2
    static let handle: CGFloat = 14
    /// How near a corner a drag must start to take it.
    static let reach: CGFloat = 28

    /// What a drag is doing, decided where it starts.
    private enum Drag {
        case moving(from: CGRect)
        case corner(anchor: CGPoint)
        case drawing
    }

    private func dragGesture(in frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard frame.width > 0, frame.height > 0 else { return }
                let start = Self.share(of: value.startLocation, in: frame)
                let now = Self.share(of: value.location, in: frame)
                if drag == nil { drag = begin(at: start, in: frame) }
                switch drag {
                case .moving(let from):
                    logoWatch.box.rect = from
                    logoWatch.box.move(by: CGVector(dx: now.x - start.x, dy: now.y - start.y))
                case .corner(let anchor): logoWatch.box.span(from: anchor, to: now)
                case .drawing: logoWatch.box.span(from: start, to: now)
                case nil: break
                }
            }
            .onEnded { _ in drag = nil }
    }

    private func begin(at start: CGPoint, in frame: CGRect) -> Drag {
        let box = logoWatch.box
        let reach = CGSize(width: Self.reach / frame.width, height: Self.reach / frame.height)
        if let corner = box.corner(near: start, reach: reach) { return .corner(anchor: box.anchor(for: corner)) }
        return box.rect.contains(start) ? .moving(from: box.rect) : .drawing
    }

    private static func share(of point: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
    }
    #endif
}

/// Over the video: what to do, and the buttons (Apple TV: the remote's).
struct LogoWatchFramerControls: View {
    @Environment(LogoWatchController.self) private var logoWatch
    @Environment(ShellModel.self) private var shell
    #if !os(tvOS)
    @FocusState private var hasKeys: Bool
    /// How many times the arrow held down has repeated.
    @State private var repeats = 0
    #endif

    var body: some View {
        ZStack {
            #if !os(tvOS)
            // Holds keyboard focus, so the arrows come here and not to the player.
            Color.clear
                .focusable()
                .focusEffectDisabled()
                .focused($hasKeys)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onAppear { hasKeys = true }
            #endif
            hints
                // Away from the box, so they never cover the logo.
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: logoWatch.box.rect.midY > 0.5 ? .top : .bottom)
                .padding(Self.margin)
                .animation(.smooth(duration: 0.25), value: logoWatch.box.rect.midY > 0.5)
            #if os(tvOS)
            // The only thing in the window that takes focus now: every button of the remote comes to it.
            RemoteButtonPad(arrow: arrow, click: click)
                .ignoresSafeArea()
            #endif
        }
        #if !os(tvOS)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: [.down, .repeat], action: arrowKey)
        #endif
        // The box belongs to the player: leaving it closes the box.
        .onChange(of: shell.selection) { logoWatch.cancelDetection() }
    }

    #if os(tvOS)
    static let margin: CGFloat = 60

    private var hints: some View {
        VStack(spacing: 10) {
            Text(logoWatch.boxMode == .move ? "1. Center the box on the logo" : "2. Size the box to fit the logo")
                .font(.headline)
            Text(logoWatch.boxMode == .move
                 ? "Put the dotted lines' crossing on the middle of the logo: arrows move the box, faster while "
                 + "held. It may hang over the edge. Then press Select to size it."
                 : "Right and left make it wider and narrower, down and up taller and shorter, about its "
                 + "middle. Play/Pause uses the box; Select moves it again.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 36)
        .padding(.vertical, 20)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .allowsHitTesting(false)
    }

    /// An arrow went down (`count` 0: one small step) or is still held (more and larger ones).
    private func arrow(_ direction: LogoBox.Direction, count: Int) {
        logoWatch.box.steer(direction, mode: logoWatch.boxMode,
                            by: count == 0 ? LogoBox.firstStep : LogoBox.step(forRepeat: count))
    }

    private func click(_ button: BoxButton) {
        switch button {
        case .select: logoWatch.boxMode = logoWatch.boxMode == .move ? .size : .move
        case .playPause: logoWatch.useBox(logoWatch.box.inPicture)
        case .back: logoWatch.cancelDetection()
        }
    }
    #else
    static let margin: CGFloat = 24

    /// An arrow key moves the box, or with Shift changes its size (right and down grow it), faster while held.
    private func arrowKey(_ press: KeyPress) -> KeyPress.Result {
        let direction: LogoBox.Direction
        switch press.key {
        case .leftArrow: direction = .leftward
        case .rightArrow: direction = .rightward
        case .upArrow: direction = .upward
        case .downArrow: direction = .downward
        default: return .ignored
        }
        repeats = press.phase == .repeat ? repeats + 1 : 0
        logoWatch.box.nudge(direction, mode: press.modifiers.contains(.shift) ? .size : .move,
                            by: repeats == 0 ? LogoBox.firstStep : LogoBox.step(forRepeat: repeats))
        return .handled
    }

    private var hints: some View {
        VStack(spacing: 12) {
            Text("Drag the box over the logo, or draw a new one. Drag a corner to fit it.")
                .font(.callout)
                .multilineTextAlignment(.center)
            #if os(macOS)
            Text("Arrow keys move the box; with Shift they change its size.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            #endif
            HStack(spacing: 12) {
                Button("Cancel", role: .cancel) { logoWatch.cancelDetection() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("logoWatch.framer.cancel")
                Button("Use This Box") { logoWatch.useBox(logoWatch.box.rect) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("logoWatch.framer.use")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
    #endif
}
