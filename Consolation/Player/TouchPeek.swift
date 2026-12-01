//
//  TouchPeek.swift
//  Consolation
//
//  Apple TV's touch peek, the rule: a tap on the Siri Remote's clickpad, without clicking or swiping, brings up the
//  timeline. It counts as the finger lifts, however long it rested and wherever it touched, so a click in progress
//  is never taken for a tap: a touch during which the clickpad was clicked down, or that slid away from where it
//  landed (a swipe), is none. Positions are the clickpad's absolute touch values (−1…1 on each axis, (0, 0) once the
//  finger lifts). RemoteTouchPeek.swift feeds it from GameController; this type is pure so it can be tested anywhere.
//

import Foundation

struct TouchPeek {
    /// How far the finger may slide from where it landed before the touch is a swipe.
    static let tapTolerance = RingJog.settleTolerance

    private struct Landing {
        let xValue: Double
        let yValue: Double
    }

    /// Where the current touch landed; nil while nothing touches.
    private var landing: Landing?
    /// The current touch clicked or slid: no tap comes of it.
    private var spent = false

    /// A new touch position (or the lift, at (0, 0)); `isPressed` is whether the clickpad is clicked down. True when
    /// the lift ends a tap.
    mutating func touch(xValue: Double, yValue: Double, isPressed: Bool) -> Bool {
        guard RingJog.radius(xValue, yValue) >= RingJog.liftRadius else {
            let tapped = landing != nil && !spent && !isPressed
            landing = nil
            spent = false
            return tapped
        }
        guard let landing else {
            self.landing = Landing(xValue: xValue, yValue: yValue)
            spent = isPressed
            return false
        }
        if isPressed || RingJog.radius(xValue - landing.xValue, yValue - landing.yValue) > Self.tapTolerance {
            spent = true
        }
        return false
    }

    /// The clickpad was clicked down: the current touch is no tap.
    mutating func pressed() {
        if landing != nil { spent = true }
    }
}
