//
//  RemoteTouchPeek.swift
//  Consolation
//
//  Apple TV: where fingers are on Siri Remotes' clickpads, and the touch peek that reads it (TouchPeek.swift has the
//  rule). UIKit only sees the clickpad's swipes and clicks, so the touch position comes from GameController's view
//  of the remote: its micro gamepad's d-pad, switched to absolute values (where the finger is on the clickpad, not a
//  window around the first contact) while anything listens. `RemoteTouchSurface` is the one owner of that switch,
//  shared by the peek and the timeline's ring jog; the remote's settings and handler are put back when the last
//  listener goes. Observing the d-pad takes nothing from UIKit: clicks and swipes still reach the focus engine.
//

#if os(tvOS)
import GameController
import SwiftUI
import UIKit

final class RemoteTouchSurface {
    static let shared = RemoteTouchSurface()

    /// A touch position on a remote (or its lift, at (0, 0)), and whether its clickpad is clicked down.
    typealias Listener = (_ remote: ObjectIdentifier, _ xValue: Double, _ yValue: Double, _ isPressed: Bool) -> Void

    /// A remote taken over, with what it had before.
    private struct Attachment {
        let controller: GCController
        let reportedAbsolute: Bool
        let allowedRotation: Bool
        let handler: GCControllerDirectionPadValueChangedHandler?
        let pressHandler: GCControllerButtonValueChangedHandler?
    }

    private var listeners: [UUID: Listener] = [:]
    private var attached: [ObjectIdentifier: Attachment] = [:]
    private var observers: [any NSObjectProtocol] = []

    /// Starts reporting to `listener`; the token stops it.
    func add(_ listener: @escaping Listener) -> UUID {
        let token = UUID()
        listeners[token] = listener
        if listeners.count == 1 { start() }
        return token
    }

    func remove(_ token: UUID) {
        guard listeners.removeValue(forKey: token) != nil, listeners.isEmpty else { return }
        stop()
    }

    /// Whether `remote`'s clickpad is clicked down now.
    func isPressed(_ remote: ObjectIdentifier) -> Bool {
        attached[remote]?.controller.microGamepad?.buttonA.isPressed ?? false
    }

    private func start() {
        GCController.controllers().forEach(attach)
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controllersChanged() }
            })
        }
    }

    private func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        attached.values.forEach(Self.restore)
        attached = [:]
    }

    private func controllersChanged() {
        let connected = Set(GCController.controllers().map(ObjectIdentifier.init))
        for (key, attachment) in attached where !connected.contains(key) {
            Self.restore(attachment)
            attached[key] = nil
            // A remote that went away lifted its finger.
            report(key, xValue: 0, yValue: 0)
        }
        GCController.controllers().forEach(attach)
    }

    /// Siri Remotes only: a touch surface (an analog d-pad) and no game controller profile. A game controller's or
    /// an IR remote's d-pad held in one direction would look like a finger resting on the clickpad.
    private func attach(_ controller: GCController) {
        let key = ObjectIdentifier(controller)
        guard attached[key] == nil, controller.extendedGamepad == nil, let pad = controller.microGamepad,
              pad.dpad.isAnalog else { return }
        attached[key] = Attachment(controller: controller, reportedAbsolute: pad.reportsAbsoluteDpadValues,
                                   allowedRotation: pad.allowsRotation, handler: pad.dpad.valueChangedHandler,
                                   pressHandler: pad.buttonA.pressedChangedHandler)
        controller.handlerQueue = .main
        pad.reportsAbsoluteDpadValues = true
        pad.allowsRotation = false
        pad.dpad.valueChangedHandler = { [weak self] _, xValue, yValue in
            MainActor.assumeIsolated { self?.report(key, xValue: Double(xValue), yValue: Double(yValue)) }
        }
        // A click doesn't move the finger: listeners hear of it with the position it has.
        pad.buttonA.pressedChangedHandler = { [weak self, weak pad] _, _, isPressed in
            MainActor.assumeIsolated {
                guard isPressed, let pad else { return }
                self?.report(key, xValue: Double(pad.dpad.xAxis.value), yValue: Double(pad.dpad.yAxis.value))
            }
        }
    }

    private static func restore(_ attachment: Attachment) {
        guard let pad = attachment.controller.microGamepad else { return }
        pad.dpad.valueChangedHandler = attachment.handler
        pad.buttonA.pressedChangedHandler = attachment.pressHandler
        pad.reportsAbsoluteDpadValues = attachment.reportedAbsolute
        pad.allowsRotation = attachment.allowedRotation
    }

    private func report(_ key: ObjectIdentifier, xValue: Double, yValue: Double) {
        let pressed = isPressed(key)
        for listener in Array(listeners.values) { listener(key, xValue, yValue, pressed) }
    }
}

extension View {
    /// Calls `onPeek` when a finger taps the remote's clickpad (touches and lifts without a click), while `isEnabled`.
    func remoteTouchPeek(isEnabled: Bool, onPeek: @escaping () -> Void) -> some View {
        background(TouchPeekBridge(isEnabled: isEnabled, onPeek: onPeek).allowsHitTesting(false))
    }
}

private struct TouchPeekBridge: UIViewRepresentable {
    let isEnabled: Bool
    let onPeek: () -> Void

    func makeUIView(context: Context) -> TouchPeekView {
        TouchPeekView()
    }

    func updateUIView(_ view: TouchPeekView, context: Context) {
        view.onPeek = onPeek
        view.isBridgeEnabled = isEnabled
    }

    static func dismantleUIView(_ view: TouchPeekView, coordinator: ()) {
        view.isBridgeEnabled = false
    }
}

private final class TouchPeekView: UIView {
    var onPeek: (() -> Void)?
    var isBridgeEnabled = false {
        didSet {
            guard isBridgeEnabled != oldValue else { return }
            if isBridgeEnabled { start() } else { stop() }
        }
    }

    private var peek = TouchPeek()
    private var token: UUID?
    /// The remote whose finger is down (a second remote is ignored until it lifts).
    private var touching: ObjectIdentifier?

    isolated deinit {
        stop()
    }

    private func start() {
        token = RemoteTouchSurface.shared.add { [weak self] remote, xValue, yValue, isPressed in
            self?.touched(remote, xValue: xValue, yValue: yValue, isPressed: isPressed)
        }
    }

    private func stop() {
        if let token { RemoteTouchSurface.shared.remove(token) }
        token = nil
        touching = nil
        peek = TouchPeek()
    }

    private func touched(_ remote: ObjectIdentifier, xValue: Double, yValue: Double, isPressed: Bool) {
        guard touching == nil || touching == remote else { return }
        touching = RingJog.radius(xValue, yValue) < RingJog.liftRadius ? nil : remote
        // A click heard while the surface reads nothing still belongs to the touch around it.
        if isPressed { peek.pressed() }
        if peek.touch(xValue: xValue, yValue: yValue, isPressed: isPressed) { fire() }
    }

    private func fire() {
        if RingJogTrace.isOn { print("Touch peek") }
        onPeek?()
    }
}
#endif
