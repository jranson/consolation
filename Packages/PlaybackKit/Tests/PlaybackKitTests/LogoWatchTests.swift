//
//  LogoWatchTests.swift
//  PlaybackKitTests
//
//  Logo Watch on made-up pictures: random shots that change from sample to sample, with a translucent striped
//  "logo" drawn over a corner of them. Nothing here is a broadcast picture.
//

import CoreGraphics
import CoreMedia
import Foundation
@testable import PlaybackKit
import Testing

/// Pictures for the tests: one field of a 320 × 180 frame (small, so the tests stay cheap in a debug build).
private struct Pictures {
    static let width = 320
    static let rows = 90
    static let frameSize = CGSize(width: 320, height: 180)
    /// Where the logo is drawn, in pixels across and field rows down.
    static let logo = (minX: 264, minRow: 8, width: 36, rows: 10)

    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    private mutating func next(_ bound: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((mixed ^ (mixed >> 31)) % UInt64(bound))
    }

    /// A new shot: a flat picture with twenty boxes of other brightness, and the logo over it when `hasLogo`.
    /// `isBusy`: every pixel its own brightness as well, like a crowd.
    mutating func picture(hasLogo: Bool, isBusy: Bool = false) -> LumaPatch {
        var luma = [UInt8](repeating: UInt8(40 + next(120)), count: Self.width * Self.rows)
        for _ in 0..<20 {
            let (left, top) = (next(Self.width - 8), next(Self.rows - 4))
            let (right, bottom) = (min(Self.width, left + 8 + next(100)), min(Self.rows, top + 4 + next(30)))
            let value = UInt8(20 + next(200))
            for row in top..<bottom {
                for column in left..<right { luma[row * Self.width + column] = value }
            }
        }
        if isBusy {
            for index in luma.indices { luma[index] = UInt8(30 + next(200)) }
        }
        if hasLogo {
            let logo = Self.logo
            for row in 0..<logo.rows {
                for column in 0..<logo.width where (column / 4 + row / 3) % 2 == 0 {
                    let index = (logo.minRow + row) * Self.width + logo.minX + column
                    luma[index] = UInt8(min(255, Int(luma[index]) / 2 + 110))
                }
            }
        }
        return LumaPatch(rect: CGRect(x: 0, y: 0, width: Self.width, height: Self.rows * 2), width: Self.width,
                         height: Self.rows, bytes: Data(luma))
    }

    mutating func sample(at seconds: Double, hasLogo: Bool) -> FrameTapSample {
        FrameTapSample(presentationTime: CMTime(seconds: seconds, preferredTimescale: 90_000),
                       frameSize: Self.frameSize, patches: [picture(hasLogo: hasLogo)])
    }

    /// What a watch's tap would deliver for `template` from `picture`.
    static func tap(_ picture: LumaPatch, for template: LogoTemplate) throws -> LumaPatch {
        let rect = LumaCopier.pixelRect(template.region, width: width, height: rows * 2,
                                        margin: LogoDetector.padding)
        return try #require(picture.cropped(to: rect))
    }
}

@Suite("Logo Watch", .serialized)
struct LogoWatchTests {
    /// A detector that has seen 10 s of shots with the logo, made once for the suite (the pictures are slow to make
    /// in a debug build), and the pictures' generator as it was left.
    private static let shared: (detector: LogoDetector, pictures: Pictures) = {
        var pictures = Pictures(seed: 7)
        // The logo is a larger share of these small pictures than of a real one.
        var settings = LogoDetector.Settings()
        settings.settledShare = 0.04
        var detector = LogoDetector(settings: settings)
        for index in 0..<20 { detector.add(pictures.sample(at: Double(index) / 2, hasLogo: true)) }
        return (detector, pictures)
    }()

    private func detected() -> (detector: LogoDetector, pictures: Pictures) { Self.shared }

    @Test func theDetectorFindsALogoDrawnOverChangingShots() throws {
        let (detector, _) = detected()
        #expect(detector.isComplete)
        let candidates = detector.candidates()
        let candidate = try #require(candidates.first)
        #expect(candidates.count == 1)
        let logo = Pictures.logo
        let drawn = CGRect(x: logo.minX, y: logo.minRow * 2, width: logo.width, height: logo.rows * 2)
        #expect(candidate.template.rect.insetBy(dx: -1, dy: -2).contains(drawn))
        #expect(candidate.template.rect.width <= drawn.width + 16)
        #expect(LogoDetector.isInCorner(candidate.template.rect, of: Pictures.frameSize))
        #expect(candidate.template.learnedMedianContrast > 0.4)
        #expect(candidate.preview.width >= logo.width)
    }

    @Test func aBoxDrawnAroundTheLogoLearnsIt() throws {
        let (detector, _) = detected()
        let logo = Pictures.logo
        let frame = Pictures.frameSize
        // A loose box around the logo, as a share of the picture.
        let loose = CGRect(x: CGFloat(logo.minX - 20) / frame.width, y: CGFloat(logo.minRow * 2 - 10) / frame.height,
                           width: CGFloat(logo.width + 40) / frame.width,
                           height: CGFloat(logo.rows * 2 + 20) / frame.height)
        let candidate = try #require(detector.candidate(in: loose))
        let found = try #require(detector.candidates().first)
        #expect(candidate.template.rect == found.template.rect, "the box tightens to what the detector finds")
        #expect(candidate.template.learnedMedianContrast > 0.4)
        // Nothing holds still in a box somewhere else, and a box outside the picture is no box.
        #expect(detector.candidate(in: CGRect(x: 0.1, y: 0.5, width: 0.3, height: 0.3)) == nil)
        #expect(detector.candidate(in: CGRect(x: 1.2, y: 0.2, width: 0.3, height: 0.3)) == nil)
    }

    @Test func itTakesAtLeastTheFewestSamples() {
        var pictures = Pictures(seed: 3)
        var settings = LogoDetector.Settings()
        settings.minimumSamples = 8
        var detector = LogoDetector(settings: settings)
        for index in 0..<7 { detector.add(pictures.sample(at: Double(index) / 2, hasLogo: true)) }
        #expect(!detector.isComplete)
        #expect(detector.progress < 1)
        #expect(LogoDetector.Settings().minimumSamples == 20)
    }

    @Test func shotsWithNothingDrawnOverThemGiveNoLogo() {
        var pictures = Pictures(seed: 11)
        var detector = LogoDetector()
        for index in 0..<12 { detector.add(pictures.sample(at: Double(index) / 2, hasLogo: false)) }
        #expect(detector.candidates().isEmpty)
    }

    @Test func aStillPictureKeepsTheDetectorWaitingForTheShotsToChange() {
        var pictures = Pictures(seed: 5)
        let still = pictures.sample(at: 0, hasLogo: true)
        var settings = LogoDetector.Settings()
        settings.minimumSamples = 4
        settings.maximumSamples = 12
        var detector = LogoDetector(settings: settings)
        // Everything is steady, so it waits, up to the most it takes.
        for _ in 0..<11 { detector.add(still) }
        #expect(!detector.isComplete)
        detector.add(still)
        #expect(detector.isComplete)
    }

    @Test func theMatcherTellsTheLogoFromItsAbsence() throws {
        let detector = detected().detector
        var pictures = detected().pictures
        let template = try #require(detector.candidates().first).template
        for _ in 0..<6 {
            let present = try Pictures.tap(pictures.picture(hasLogo: true), for: template)
            let absent = try Pictures.tap(pictures.picture(hasLogo: false), for: template)
            #expect(LogoMatcher.contrast(of: present, frameSize: Pictures.frameSize, template: template)
                    >= template.threshold)
            #expect(LogoMatcher.contrast(of: absent, frameSize: Pictures.frameSize, template: template)
                    < template.threshold)
        }
    }

    @Test func aTemplateSurvivesSaving() throws {
        let template = try #require(detected().detector.candidates().first).template
        let saved = try JSONEncoder().encode(template)
        #expect(try JSONDecoder().decode(LogoTemplate.self, from: saved) == template)
        #expect(template.edgeCount > LogoDetector.minimumEdges)
        #expect(LogoTemplate.bitset([1, 0, 0, 1, 0, 0, 0, 0, 1]) == Data([0b0000_1001, 0b0000_0001]))
    }

    @Test func aWatchMutesInTheBreakAndComesBackWithTheLogo() throws {
        let detector = detected().detector
        var pictures = detected().pictures
        let template = try #require(detector.candidates().first).template
        var watcher = LogoWatcher(templates: [template])
        #expect(watcher.request.regions == [template.region])
        var events: [Double: LogoWatchMachine.Event] = [:]
        // Program until 5 s, a break until 10 s, then the program again.
        for index in 0..<30 {
            let time = Double(index) / 2
            let picture = pictures.picture(hasLogo: time < 5 || time >= 10)
            let sample = FrameTapSample(presentationTime: CMTime(seconds: time, preferredTimescale: 90_000),
                                        frameSize: Pictures.frameSize,
                                        patches: [try Pictures.tap(picture, for: template)])
            if let event = watcher.ingest(sample) { events[time] = event }
        }
        // Back at the second picture that shows the logo, and a second after that the sound is.
        #expect(events == [6.5: .muted, 11.5: .unmuted])
    }

    /// A translucent logo's edges drown in a crowd's: not seeing it there must not read as a break.
    @Test func aLogoLostInABusyPictureIsNotTakenForGone() throws {
        let detector = detected().detector
        var pictures = detected().pictures
        let template = try #require(detector.candidates().first).template
        var watcher = LogoWatcher(templates: [template])
        var events: [Double: LogoWatchMachine.Event] = [:]
        // The program over calm shots until 3 s, over a crowd until 9 s, a break (calm, then busy) until 16 s,
        // then the program over a crowd, and over calm shots from 19 s.
        for index in 0..<44 {
            let time = Double(index) / 2
            let isBusy = (3..<9).contains(time) || (12..<19).contains(time)
            let picture = pictures.picture(hasLogo: time < 9 || time >= 16, isBusy: isBusy)
            let tapped = try Pictures.tap(picture, for: template)
            if isBusy {
                #expect(LogoMatcher.reading(of: tapped, frameSize: Pictures.frameSize, template: template).isBusy)
            }
            let sample = FrameTapSample(presentationTime: CMTime(seconds: time, preferredTimescale: 90_000),
                                        frameSize: Pictures.frameSize, patches: [tapped])
            if let event = watcher.ingest(sample) { events[time] = event }
        }
        #expect(events == [10.5: .muted, 20.5: .unmuted])
    }

    /// One picture of a break that reads as the logo, with busy ones after it, must not bring the sound back; a
    /// logo hidden for a moment in the program must not take it away.
    @Test func oneStrayPictureInABreakDoesNotBringTheSoundBack() throws {
        let detector = detected().detector
        var pictures = detected().pictures
        let template = try #require(detector.candidates().first).template
        var watcher = LogoWatcher(templates: [template])
        var events: [Double: LogoWatchMachine.Event] = [:]
        // The program until 5 s, a break until 20 s with the logo's look-alike at 12 s and busy pictures for 2 s
        // after it, the program again, with the logo hidden from 26 to 27 s.
        for index in 0..<60 {
            let time = Double(index) / 2
            let hasLogo = time < 5 || time == 12 || (time >= 20 && !(26..<27).contains(time))
            let picture = pictures.picture(hasLogo: hasLogo, isBusy: (12.5..<14.5).contains(time))
            let sample = FrameTapSample(presentationTime: CMTime(seconds: time, preferredTimescale: 90_000),
                                        frameSize: Pictures.frameSize,
                                        patches: [try Pictures.tap(picture, for: template)])
            if let event = watcher.ingest(sample) { events[time] = event }
        }
        #expect(events == [6.5: .muted, 21.5: .unmuted])
    }
}

@Suite("Logo Watch timing")
struct LogoWatchMachineTests {
    /// Feeds samples half a second apart from `start`; returns the events by time.
    private func run(_ machine: inout LogoWatchMachine, from start: Double, _ breaks: [Bool])
        -> [Double: LogoWatchMachine.Event] {
        var events: [Double: LogoWatchMachine.Event] = [:]
        for (index, isBreak) in breaks.enumerated() {
            let time = start + Double(index) / 2
            if let event = machine.ingest(isBreak: isBreak, at: time) { events[time] = event }
        }
        return events
    }

    @Test func soundGoesAfterOneAndAHalfSecondsAndReturnsAfterOne() {
        var machine = LogoWatchMachine()
        let events = run(&machine, from: 0, [false, true, true, true, true, true, false, false, false])
        // Gone at 0.5 s: muted at 2 s. Back at 3 s: unmuted at 4 s.
        #expect(events == [2: .muted, 4: .unmuted])
        #expect(machine.state == .watching)
    }

    @Test func aWipeThatHidesTheLogoForASecondDoesNotMute() {
        var machine = LogoWatchMachine()
        #expect(run(&machine, from: 0, [false, true, true, true, false, false]).isEmpty)
        #expect(!machine.isMuted)
    }

    @Test func aGlimpseOfTheLogoInABreakKeepsItMuted() {
        var machine = LogoWatchMachine()
        let events = run(&machine, from: 0, [true, true, true, true, false, true, true, false, true])
        #expect(events == [1.5: .muted])
        #expect(machine.isMuted)
    }

    @Test func aMuteNeverLastsLongerThanTheLongestMute() {
        var settings = LogoWatchMachine.Settings()
        settings.longestMute = 4
        var machine = LogoWatchMachine(settings: settings)
        let events = run(&machine, from: 0, [Bool](repeating: true, count: 20))
        #expect(events == [1.5: .muted, 5.5: .longestMuteReached])
        #expect(!machine.isMuted)
        // It stands down for the rest of this break, and mutes again in the next one.
        let later = run(&machine, from: 10, [true, true, false, false, false, false, true, true, true, true])
        #expect(later == [14.5: .muted])
    }

    @Test func unmutingByHandStandsDownUntilTheBreakIsOver() {
        var machine = LogoWatchMachine()
        _ = run(&machine, from: 0, [true, true, true, true])
        #expect(machine.isMuted)
        #expect(machine.override() == .unmuted)
        #expect(!machine.isMuted)
        #expect(run(&machine, from: 2, [true, true, true, true, true, true]).isEmpty)
        #expect(machine.override() == nil)
    }

    @Test func aSeekStartsTheCountAgain() {
        var machine = LogoWatchMachine()
        _ = run(&machine, from: 0, [true, true, true])
        // One sample short of muting; then the stream jumps an hour ahead.
        #expect(run(&machine, from: 3600, [true, true, true]).isEmpty)
        #expect(run(&machine, from: 3601.5, [true]) == [3601.5: .muted])
    }

    @Test func aBreakGraphicMutesWhileItShowsAndAnyProgramLogoKeepsTheSound() {
        func template(_ polarity: LogoTemplate.Polarity) -> LogoTemplate {
            LogoTemplate(polarity: polarity, rect: CGRect(x: 0, y: 0, width: 8, height: 8),
                         learnedFrameSize: CGSize(width: 64, height: 64), horizontal: [], vertical: [],
                         learnedMedianContrast: 0.5)
        }
        let program = [template(.muteWhenAbsent), template(.muteWhenAbsent)]
        #expect(!LogoWatcher.isBreak(program, [false, true]))
        #expect(LogoWatcher.isBreak(program, [false, false]))
        #expect(!LogoWatcher.isBreak(program, [false, nil]), "a logo not yet read doesn't make a break")
        let graphic = [template(.muteWhenPresent)]
        #expect(LogoWatcher.isBreak(graphic, [true]))
        #expect(!LogoWatcher.isBreak(graphic, [false]))
        #expect(!LogoWatcher.isBreak(graphic, [nil]))

        // Seen at its threshold; kept down to a share of it; over a busy picture a low score changes nothing.
        let logo = template(.muteWhenAbsent)
        let faint = LogoMatcher.Reading(matched: 0.14, background: 0)
        #expect(LogoWatcher.isShown(faint, template: logo, wasShown: false) == false)
        #expect(LogoWatcher.isShown(faint, template: logo, wasShown: true) == true)
        let drowned = LogoMatcher.Reading(matched: 0.72, background: 0.7)
        #expect(LogoWatcher.isShown(drowned, template: logo, wasShown: true) == true)
        #expect(LogoWatcher.isShown(drowned, template: logo, wasShown: false) == false)
        #expect(LogoWatcher.isShown(drowned, template: logo, wasShown: nil) == nil)
        #expect(LogoWatcher.isShown(LogoMatcher.Reading(matched: 0.9, background: 0.7), template: logo,
                                    wasShown: false) == true)
    }

    @Test func aLogoThatIsGoneComesBackOnlyOnAFirmReading() {
        let logo = LogoTemplate(rect: CGRect(x: 0, y: 0, width: 8, height: 8),
                                learnedFrameSize: CGSize(width: 64, height: 64), horizontal: [], vertical: [],
                                learnedMedianContrast: 0.9)
        #expect(logo.returnThreshold > logo.threshold)
        // What a commercial's own edges reach where the logo was: over the threshold, short of the logo itself.
        let chance = LogoMatcher.Reading(matched: 0.6, background: 0.35)
        #expect(chance.contrast >= logo.threshold)
        #expect(LogoWatcher.isShown(chance, template: logo, wasShown: false) == false, "the break goes on")
        #expect(LogoWatcher.isShown(chance, template: logo, wasShown: true) == true, "a logo that shows stays")
        #expect(LogoWatcher.isShown(chance, template: logo, wasShown: nil) == true)
        // Busy as well: still no way back for a logo that was gone.
        #expect(LogoWatcher.isShown(LogoMatcher.Reading(matched: 0.65, background: 0.45), template: logo,
                                    wasShown: false) == false)
        #expect(LogoWatcher.isShown(LogoMatcher.Reading(matched: 0.8, background: 0.3), template: logo,
                                    wasShown: false) == true)
        // A faint logo's bar never falls under its threshold.
        var faint = logo
        faint.learnedMedianContrast = 0.15
        #expect(faint.returnThreshold == faint.threshold)
    }
}
