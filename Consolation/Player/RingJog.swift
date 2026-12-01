//
//  RingJog.swift
//  Consolation
//
//  Apple TV's ring jog, the math: touching and holding (without pressing) the outer ring of the Siri Remote's clickpad,
//  then swirling around it, fine-tunes the scrub-to time. A touch that rests on the ring for half a second, without
//  moving or clicking, starts a jog (a finger still settling as it lands may shift first); from then on the angle the finger travels around the ring moves the timeline's
//  dot, clockwise forward and counterclockwise back, until the finger lifts or clicks. Positions are the clickpad's
//  absolute touch values (−1…1 on each axis, y pointing up, (0, 0) once the finger lifts). RemoteRingJog.swift feeds it
//  from GameController; this type is pure so it can be tested anywhere.
//

import Foundation

struct RingJog {
    enum Event: Equatable {
        case began
        /// Seconds to move the dot: positive (clockwise) forward, negative back.
        case moved(Double)
        case ended
    }

    /// The outer ring: a touch at least this far from the centre.
    static let ringRadius = 0.6
    /// While jogging, angles are read only this far out (near the centre a small slip is a big angle).
    static let trackRadius = 0.35
    /// Nearer the centre than this nothing touches: the surface reads (0, 0) once the finger lifts.
    static let liftRadius = 0.02
    /// How far a resting finger may drift before the touch counts as a swipe instead.
    static let stillTolerance = 0.15
    /// A finger rolls and shifts as it lands: for this long a move starts the rest over where the finger now is,
    /// unless it has gone further from where it landed than `settleTolerance` (a swipe).
    static let settleDuration: Duration = .milliseconds(300)
    static let settleTolerance = 0.4
    static let holdDuration: Duration = .milliseconds(500)
    /// One full turn of the ring. Fine-tuning: about a second for every 6°, the same on a half-hour show and a
    /// three-hour film. Clicks (10 s and up) and swipes (the whole timeline per swipe) cover the long moves; a few
    /// turns still reach a few minutes.
    static let secondsPerTurn = 60.0

    /// Why a touch isn't a jog.
    enum Miss: String {
        case clicked = "clicked"
        case moved = "moved"
        case insideRing = "inside the ring"
        case tooShort = "lifted too soon"
    }

    private(set) var isJogging = false
    private struct Point {
        let xValue: Double
        let yValue: Double
        let time: ContinuousClock.Instant

        func distance(_ xValue: Double, _ yValue: Double) -> Double {
            RingJog.radius(xValue - self.xValue, yValue - self.yValue)
        }
    }

    /// Where and when the current touch landed; nil while nothing touches.
    private var landing: Point?
    /// Where and since when it rests: the landing, or where the finger settled just after.
    private var rest: Point?
    /// The current touch moved or clicked: it can't become a jog before the finger lifts.
    private var spoiled: Miss?
    /// While jogging, the finger's last angle on the ring (radians, counterclockwise from the right).
    private var lastAngle: Double?

    /// When the resting touch becomes a jog if it stays as it is; nil when it can't.
    var holdDeadline: ContinuousClock.Instant? {
        guard let rest, spoiled == nil, !isJogging, restRadius >= Self.ringRadius else { return nil }
        return rest.time + Self.holdDuration
    }

    /// How far from the centre the touch rests (0 while nothing touches).
    var restRadius: Double {
        rest.map { Self.radius($0.xValue, $0.yValue) } ?? 0
    }

    /// Why the current touch isn't a jog (so far); nil while it is one, or nothing touches.
    var miss: Miss? {
        guard rest != nil, !isJogging else { return nil }
        return spoiled ?? (restRadius < Self.ringRadius ? .insideRing : .tooShort)
    }

    /// A new touch position (or the lift, at (0, 0)); `isPressed` is whether the clickpad is clicked down.
    mutating func touch(xValue: Double, yValue: Double, isPressed: Bool,
                        now: ContinuousClock.Instant = .now) -> Event? {
        let radius = Self.radius(xValue, yValue)
        if radius < Self.liftRadius { return reset() }
        guard let landing, let rest else {
            landing = Point(xValue: xValue, yValue: yValue, time: now)
            rest = landing
            spoiled = isPressed ? .clicked : nil
            return nil
        }
        if isJogging {
            if isPressed { return end() }
            return turn(to: atan2(yValue, xValue), radius: radius)
        }
        if spoiled == nil, !isPressed, rest.distance(xValue, yValue) > Self.stillTolerance {
            let settling = now - landing.time <= Self.settleDuration
                && landing.distance(xValue, yValue) <= Self.settleTolerance
            if settling {
                self.rest = Point(xValue: xValue, yValue: yValue, time: now)
            } else {
                spoiled = .moved
            }
        }
        return holdElapsed(isPressed: isPressed, now: now)
    }

    /// Time passed with the finger resting (no new position since): the jog begins once the hold is long enough.
    mutating func holdElapsed(isPressed: Bool, now: ContinuousClock.Instant = .now) -> Event? {
        if isPressed, landing != nil { spoiled = .clicked }
        guard let deadline = holdDeadline, now >= deadline else { return nil }
        isJogging = true
        // The next position sets the starting angle, so the drift allowed while resting never moves the dot.
        lastAngle = nil
        return .began
    }

    /// The finger lifted, or the remote or the timeline let go: ends a jog in progress.
    mutating func reset() -> Event? {
        let wasJogging = isJogging
        isJogging = false
        lastAngle = nil
        landing = nil
        rest = nil
        spoiled = nil
        return wasJogging ? .ended : nil
    }

    /// A click ends the jog; the finger must lift before the next one.
    private mutating func end() -> Event {
        isJogging = false
        lastAngle = nil
        spoiled = .clicked
        return .ended
    }

    private mutating func turn(to angle: Double, radius: Double) -> Event? {
        guard radius >= Self.trackRadius else {
            lastAngle = nil
            return nil
        }
        let previous = lastAngle
        lastAngle = angle
        guard let previous else { return nil }
        let seconds = Self.seconds(turning: Self.angleDelta(from: previous, to: angle))
        return seconds == 0 ? nil : .moved(seconds)
    }

    /// The shortest signed turn from one angle to another (radians, −π…π), across the ±π seam too.
    static func angleDelta(from start: Double, to end: Double) -> Double {
        var delta = (end - start).truncatingRemainder(dividingBy: 2 * .pi)
        if delta > .pi {
            delta -= 2 * .pi
        } else if delta < -.pi {
            delta += 2 * .pi
        }
        return delta
    }

    /// Seconds for a turn. The surface's y axis points up, so angles grow counterclockwise: clockwise (a negative
    /// delta) goes forward.
    static func seconds(turning delta: Double) -> Double {
        -delta / (2 * .pi) * secondsPerTurn
    }

    static func radius(_ xValue: Double, _ yValue: Double) -> Double {
        (xValue * xValue + yValue * yValue).squareRoot()
    }
}
