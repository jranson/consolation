//
//  TouchPeekTests.swift
//  ConsolationTests
//

import Foundation
import Testing
@testable import Consolation

/// The Apple TV touch peek's rules: which touches bring up the timeline.
struct TouchPeekTests {
    /// A touch that has landed.
    private func touching(xValue: Double = 0.1, yValue: Double = -0.2) -> TouchPeek {
        var peek = TouchPeek()
        _ = peek.touch(xValue: xValue, yValue: yValue, isPressed: false)
        return peek
    }

    @Test func aTapPeeksAsTheFingerLiftsAndNotBefore() {
        var peek = TouchPeek()
        let landed = peek.touch(xValue: 0.1, yValue: -0.2, isPressed: false)
        let resting = peek.touch(xValue: 0.12, yValue: -0.2, isPressed: false)
        #expect(!landed && !resting, "nothing while the finger is down, however long")
        let lifted = peek.touch(xValue: 0, yValue: 0, isPressed: false)
        #expect(lifted)
        let again = peek.touch(xValue: 0, yValue: 0, isPressed: false)
        #expect(!again, "nothing touches")
    }

    @Test func aTapAnywhereCounts() {
        var ring = touching(xValue: 0.9, yValue: 0)
        let lifted = ring.touch(xValue: 0, yValue: 0, isPressed: false)
        #expect(lifted, "on the ring too")
    }

    @Test func aClickIsNeverATap() {
        var click = touching()
        _ = click.touch(xValue: 0.1, yValue: -0.2, isPressed: true)
        let released = click.touch(xValue: 0.1, yValue: -0.2, isPressed: false)
        let lifted = click.touch(xValue: 0, yValue: 0, isPressed: false)
        #expect(!released && !lifted, "clicked with a new position")

        var still = touching()
        still.pressed()
        let stillLifted = still.touch(xValue: 0, yValue: 0, isPressed: false)
        #expect(!stillLifted, "clicked without the finger moving")

        var down = TouchPeek()
        _ = down.touch(xValue: 0.1, yValue: 0, isPressed: true)
        let downLifted = down.touch(xValue: 0, yValue: 0, isPressed: false)
        #expect(!downLifted, "it landed clicking")

        var held = touching()
        let heldLifted = held.touch(xValue: 0, yValue: 0, isPressed: true)
        #expect(!heldLifted, "still clicked down as it lifts")
    }

    @Test func aSwipeIsNoTap() {
        var swipe = touching(xValue: -0.5, yValue: 0)
        _ = swipe.touch(xValue: 0.5, yValue: 0, isPressed: false)
        _ = swipe.touch(xValue: -0.45, yValue: 0, isPressed: false)
        let lifted = swipe.touch(xValue: 0, yValue: 0, isPressed: false)
        #expect(!lifted, "even when it comes back")
    }

    @Test func eachTouchStartsOver() {
        var peek = touching()
        peek.pressed()
        let first = peek.touch(xValue: 0, yValue: 0, isPressed: false)
        peek.pressed()
        _ = peek.touch(xValue: 0.2, yValue: 0.2, isPressed: false)
        let second = peek.touch(xValue: 0, yValue: 0, isPressed: false)
        #expect(!first && second, "a click, then a tap")
    }
}
