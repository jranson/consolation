//
//  RemoteRingJog.swift
//  Consolation
//
//  Apple TV: the ring jog on the focused timeline (RingJog.swift has the rules). The touch position comes from
//  `RemoteTouchSurface` (RemoteTouchPeek.swift), GameController's view of the Siri Remote, only while the timeline
//  wants it.
//

#if os(tvOS)
import SwiftUI
import UIKit

extension View {
    /// Calls `onJog` with the ring jog's events while `isEnabled`.
    func remoteRingJog(isEnabled: Bool, onJog: @escaping (RingJog.Event) -> Void) -> some View {
        background(RingJogBridge(isEnabled: isEnabled, onJog: onJog).allowsHitTesting(false))
    }
}

/// `CONSOLATION_FOCUS_TRACE=1` (`make run-device … TRACE=focus`) prints each jog's start and end, and for every other
/// touch on the focused timeline where it rested and why it was no jog.
enum RingJogTrace {
    static let isOn = ProcessInfo.processInfo.environment["CONSOLATION_FOCUS_TRACE"] == "1"
}

private struct RingJogBridge: UIViewRepresentable {
    let isEnabled: Bool
    let onJog: (RingJog.Event) -> Void

    func makeUIView(context: Context) -> RingJogView {
        RingJogView()
    }

    func updateUIView(_ view: RingJogView, context: Context) {
        view.onJog = onJog
        view.isBridgeEnabled = isEnabled
    }

    static func dismantleUIView(_ view: RingJogView, coordinator: ()) {
        view.isBridgeEnabled = false
    }
}

private final class RingJogView: UIView {
    var onJog: ((RingJog.Event) -> Void)?
    var isBridgeEnabled = false {
        didSet {
            guard isBridgeEnabled != oldValue else { return }
            if isBridgeEnabled { start() } else { stop() }
        }
    }

    private var jog = RingJog()
    private var token: UUID?
    /// The remote whose finger is down (a second remote is ignored until it lifts).
    private var touching: ObjectIdentifier?
    private var holdTimer: Task<Void, Never>?
    /// Seconds moved in the current jog, for the trace.
    private var travelled = 0.0
    /// The current touch became a jog, for the trace.
    private var jogged = false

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
        endTouch()
    }

    private func touched(_ key: ObjectIdentifier, xValue: Double, yValue: Double, isPressed: Bool) {
        guard touching == nil || touching == key else { return }
        let lifted = RingJog.radius(xValue, yValue) < RingJog.liftRadius
        touching = lifted ? nil : key
        if lifted { traceMiss() }
        emit(jog.touch(xValue: xValue, yValue: yValue, isPressed: isPressed))
        scheduleHoldCheck()
    }

    /// A resting finger sends no new positions, so a timer looks again when the hold would be long enough.
    private func scheduleHoldCheck() {
        // The deadline moves while the finger settles.
        holdTimer?.cancel()
        holdTimer = nil
        guard let deadline = jog.holdDeadline else { return }
        holdTimer = Task { [weak self] in
            try? await Task.sleep(until: deadline + .milliseconds(5), clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.holdTimer = nil
            self?.checkHold()
        }
    }

    private func checkHold() {
        guard let key = touching else { return }
        emit(jog.holdElapsed(isPressed: RemoteTouchSurface.shared.isPressed(key)))
        scheduleHoldCheck()
    }

    private func endTouch() {
        holdTimer?.cancel()
        holdTimer = nil
        touching = nil
        jogged = false
        emit(jog.reset())
    }

    /// The finger lifts: says where a touch that was no jog rested, and why it wasn't one.
    private func traceMiss() {
        defer { jogged = false }
        guard RingJogTrace.isOn, !jogged, let miss = jog.miss else { return }
        print("Timeline touch at radius \(String(format: "%.2f", jog.restRadius)), no jog: \(miss.rawValue)")
    }

    private func emit(_ event: RingJog.Event?) {
        guard let event else { return }
        switch event {
        case .began:
            travelled = 0
            jogged = true
            if RingJogTrace.isOn { print("Timeline jog began") }
        case .moved(let seconds):
            travelled += seconds
        case .ended:
            if RingJogTrace.isOn { print("Timeline jog ended, moved \(String(format: "%+.1f", travelled)) s") }
        }
        onJog?(event)
    }
}
#endif
