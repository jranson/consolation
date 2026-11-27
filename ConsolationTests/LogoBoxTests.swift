//
//  LogoBoxTests.swift
//  ConsolationTests
//
//  The box drawn around a logo by hand: it stays inside the picture, never gets smaller than a logo can be, and an
//  arrow held down moves it faster the longer it is held.
//

import CoreGraphics
import Testing
@testable import Consolation

@Suite("Logo box")
struct LogoBoxTests {
    private func isClose(_ first: CGFloat, _ second: CGFloat) -> Bool { abs(first - second) < 0.000_1 }

    @Test func movingStopsAtThePicturesEdges() {
        var box = LogoBox()
        box.rect = CGRect(x: 0.5, y: 0.5, width: 0.2, height: 0.1)
        box.nudge(.rightward, mode: .move, by: 0.1)
        #expect(isClose(box.rect.minX, 0.6))
        box.nudge(.rightward, mode: .move, by: 0.9)
        #expect(isClose(box.rect.maxX, 1))
        box.nudge(.upward, mode: .move, by: 2)
        #expect(isClose(box.rect.minY, 0))
        #expect(isClose(box.rect.width, 0.2) && isClose(box.rect.height, 0.1), "moving keeps the size")
    }

    @Test func sizingGrowsAboutTheMiddleAndStaysInsideThePicture() {
        var box = LogoBox()
        box.rect = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        box.nudge(.rightward, mode: .size, by: 0.05)
        #expect(isClose(box.rect.width, 0.3) && isClose(box.rect.midX, 0.5))
        box.nudge(.upward, mode: .size, by: 0.05)
        #expect(isClose(box.rect.height, 0.1) && isClose(box.rect.midY, 0.5))
        box.nudge(.leftward, mode: .size, by: 5)
        #expect(isClose(box.rect.width, LogoBox.minimumSide), "never smaller than a logo can be")

        box.rect = CGRect(x: 0.9, y: 0.9, width: 0.1, height: 0.1)
        box.nudge(.rightward, mode: .size, by: 0.05)
        box.nudge(.downward, mode: .size, by: 0.05)
        #expect(isClose(box.rect.maxX, 1) && isClose(box.rect.maxY, 1), "a box in the corner grows inward")
        #expect(isClose(box.rect.width, 0.2) && isClose(box.rect.height, 0.2))
    }

    @Test func aDragDrawsABoxBetweenItsEndsInsideThePicture() {
        var box = LogoBox()
        box.span(from: CGPoint(x: 0.9, y: 0.8), to: CGPoint(x: 0.7, y: 1.4))
        #expect(isClose(box.rect.minX, 0.7) && isClose(box.rect.maxX, 0.9))
        #expect(isClose(box.rect.minY, 0.8) && isClose(box.rect.maxY, 1))
        box.span(from: CGPoint(x: 0.99, y: 0.99), to: CGPoint(x: 0.995, y: 0.995))
        #expect(isClose(box.rect.width, LogoBox.minimumSide) && isClose(box.rect.maxX, 1))
    }

    @Test func aCornerIsTakenOnlyWithinReachAndItsOppositeStaysPut() {
        var box = LogoBox()
        box.rect = CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
        let reach = CGSize(width: 0.03, height: 0.03)
        #expect(box.corner(near: CGPoint(x: 0.61, y: 0.59), reach: reach) == .bottomRight)
        #expect(box.corner(near: CGPoint(x: 0.4, y: 0.4), reach: reach) == nil)
        #expect(box.anchor(for: .bottomRight) == CGPoint(x: 0.2, y: 0.2))
    }

    @Test func anArrowHeldDownGoesFasterUpToALimit() {
        #expect(LogoBox.step(forRepeat: 0) == LogoBox.firstStep)
        #expect(LogoBox.step(forRepeat: 8) > LogoBox.step(forRepeat: 2))
        #expect(LogoBox.step(forRepeat: 500) == LogoBox.fastestStep)
    }

    @Test func theLivePictureKeepsToACornerTheBoxLeavesFree() {
        let window = CGSize(width: 1920, height: 1080)
        let size = CGSize(width: 320, height: 180)
        func place(_ box: CGRect) -> CGRect? {
            LogoBox.pipFrame(avoiding: box, in: window, size: size, inset: 20)
        }
        // A box in the lower right: the live picture goes to the lower left (the hints are at the top).
        #expect(place(CGRect(x: 1500, y: 800, width: 300, height: 200))
                == CGRect(x: 20, y: 880, width: 320, height: 180))
        // In the upper right: the upper left.
        #expect(place(CGRect(x: 1500, y: 60, width: 300, height: 200)) == CGRect(x: 20, y: 20, width: 320, height: 180))
        // A box across the whole bottom: a corner at the top.
        #expect(place(CGRect(x: 0, y: 700, width: 1920, height: 380))?.minY == 20)
        // A box over nearly everything leaves no room: the live picture hides.
        #expect(place(CGRect(x: 100, y: 100, width: 1720, height: 880)) == nil)
        // Under a status bar, the top corners sit below it.
        #expect(LogoBox.pipFrame(avoiding: CGRect(x: 1500, y: 60, width: 300, height: 200), in: window, size: size,
                                 inset: 20, top: 32)?.minY == 38)
        // A narrow window keeps the top corners for the hints.
        let phone = CGSize(width: 844, height: 390)
        #expect(LogoBox.pipFrame(avoiding: CGRect(x: 0, y: 200, width: 844, height: 190), in: phone, size: size,
                                 inset: 20) == nil)
    }

    /// Apple TV: the box's middle reaches the picture's corner, the box hanging over the edge, and sizing leaves
    /// the middle where it is.
    @Test func steeredByItsMiddleTheBoxMayHangOverTheEdge() {
        var box = LogoBox()
        let size = box.rect.size
        box.steer(.rightward, mode: .move, by: 0.2)
        #expect(abs(box.rect.midX - 1) < 0.000_1, "the middle stops at the picture's edge")
        #expect(box.rect.maxX > 1, "the box hangs over it")
        #expect(abs(box.rect.width - size.width) < 0.000_1)
        box.steer(.upward, mode: .move, by: 5)
        #expect(abs(box.rect.midY) < 0.000_1)

        box.steer(.leftward, mode: .move, by: 0.03)
        box.steer(.downward, mode: .move, by: 0.04)
        let middle = CGPoint(x: box.rect.midX, y: box.rect.midY)
        box.steer(.leftward, mode: .size, by: 0.05)
        box.steer(.upward, mode: .size, by: 0.07)
        #expect(abs(box.rect.midX - middle.x) < 0.000_1 && abs(box.rect.midY - middle.y) < 0.000_1)
        #expect(abs(box.rect.width - (size.width - 0.1)) < 0.000_1)
        box.steer(.rightward, mode: .size, by: 5)
        #expect(box.rect.width == 1)

        // What is learned from is the part inside the picture.
        #expect(box.inPicture.minX >= 0 && box.inPicture.maxX <= 1 && box.inPicture.minY >= 0)
        #expect(abs(box.inPicture.maxX - 1) < 0.000_1)
    }
}
