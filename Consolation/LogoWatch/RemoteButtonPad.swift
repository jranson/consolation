//
//  RemoteButtonPad.swift
//  Consolation
//
//  tvOS: a clear view that holds focus and reads the remote's buttons itself, for a screen that is steered rather
//  than navigated (Logo Watch's box). SwiftUI's commands say an arrow was pressed, not how long it is held, and on
//  a real remote they shared the presses with the focus system: Select needed two clicks, a held arrow could go on
//  after it was let go, and Play/Pause reached the player. As the focused view, this one gets every arrow press
//  from its start to its end, and a held arrow repeats only while its press is still down. Select, Play/Pause and
//  Back are clicks, taken by tap recognizers of its own (the way UIKit apps take them): recognizers further up,
//  such as SwiftUI's for its Play/Pause command, otherwise claim the press and this view only sees it cancelled.
//

#if os(tvOS)
import SwiftUI
import UIKit

/// A button the pad reports a click of.
enum BoxButton: Equatable {
    case select
    case playPause
    case back
}

struct RemoteButtonPad: UIViewRepresentable {
    /// An arrow went down (repeat 0) or is still held (1, 2, and so on, twenty a second after a short wait).
    let arrow: (LogoBox.Direction, Int) -> Void
    /// Select, Play/Pause or Back was pressed and let go.
    let click: (BoxButton) -> Void

    func makeUIView(context: Context) -> RemoteButtonPadView {
        RemoteButtonPadView()
    }

    func updateUIView(_ view: RemoteButtonPadView, context: Context) {
        view.arrow = arrow
        view.click = click
    }
}

final class RemoteButtonPadView: UIView {
    static let directions: [UIPress.PressType: LogoBox.Direction] = [
        .leftArrow: .leftward, .rightArrow: .rightward, .upArrow: .upward, .downArrow: .downward
    ]
    static let buttons: [UIPress.PressType: BoxButton] = [
        .select: .select, .playPause: .playPause, .menu: .back
    ]
    /// How long an arrow is held before it repeats, and how often it does.
    static let repeatDelay: Duration = .milliseconds(350)
    static let repeatInterval: Duration = .milliseconds(50)
    /// A held arrow stops by itself after this many repeats, whatever the press says.
    static let longestHold = 300

    var arrow: ((LogoBox.Direction, Int) -> Void)?
    var click: ((BoxButton) -> Void)?
    /// The arrow press that is down.
    private var held: UIPress?
    private var repeating: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        for (type, button) in Self.buttons {
            let recognizer = BoxButtonRecognizer(button: button, target: self, action: #selector(clicked(_:)))
            recognizer.allowedPressTypes = [NSNumber(value: type.rawValue)]
            addGestureRecognizer(recognizer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    @objc private func clicked(_ recognizer: BoxButtonRecognizer) {
        click?(recognizer.button)
    }

    override var canBecomeFocused: Bool { true }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { letGo() } else { setNeedsFocusUpdate() }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        if context.nextFocusedView !== self { letGo() }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var others: Set<UIPress> = []
        for press in presses {
            if let direction = Self.directions[press.type] {
                hold(press, direction)
            } else if Self.buttons[press.type] == nil {
                // Select, Play/Pause and Back are the recognizers'; they go no further either.
                others.insert(press)
            }
        }
        if !others.isEmpty { super.pressesBegan(others, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let others = finish(presses)
        if !others.isEmpty { super.pressesEnded(others, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let others = finish(presses)
        if !others.isEmpty { super.pressesCancelled(others, with: event) }
    }

    /// Ends the presses that are this view's; returns the rest.
    private func finish(_ presses: Set<UIPress>) -> Set<UIPress> {
        var others: Set<UIPress> = []
        for press in presses {
            if Self.directions[press.type] != nil {
                // Any arrow coming up ends the hold: only one is ever down on a remote.
                letGo()
            } else if Self.buttons[press.type] == nil {
                others.insert(press)
            }
        }
        return others
    }

    private func hold(_ press: UIPress, _ direction: LogoBox.Direction) {
        letGo()
        held = press
        arrow?(direction, 0)
        repeating = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.repeatDelay)) != nil else { return }
            for count in 1...Self.longestHold {
                guard !Task.isCancelled, let self, self.isHeld(press) else { break }
                self.arrow?(direction, count)
                try? await Task.sleep(for: Self.repeatInterval)
            }
            if !Task.isCancelled { self?.letGo() }
        }
    }

    /// The press is still down, as the press itself says (its end may never be reported here).
    private func isHeld(_ press: UIPress) -> Bool {
        guard held === press, window != nil, isFocused else { return false }
        switch press.phase {
        case .began, .changed, .stationary: return true
        case .ended, .cancelled: return false
        @unknown default: return false
        }
    }

    private func letGo() {
        repeating?.cancel()
        repeating = nil
        held = nil
    }
}
private final class BoxButtonRecognizer: UITapGestureRecognizer {
    let button: BoxButton

    init(button: BoxButton, target: Any?, action: Selector?) {
        self.button = button
        super.init(target: target, action: action)
    }
}
#endif
