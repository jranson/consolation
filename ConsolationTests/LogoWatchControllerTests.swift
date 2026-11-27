//
//  LogoWatchControllerTests.swift
//  ConsolationTests
//
//  Logo Watch over the player session: a saved watch is changed without reading pictures again, and every tile that
//  has one is watched, so a tile in a break is still silent when multi-view's audio comes back to it. Engines are
//  fakes that deliver the samples the test sends; nothing connects.
//

#if os(macOS)
import AppKit
#else
import UIKit
#endif
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import PlaybackKit
import PlayerKit
import QuartzCore
import Testing
@testable import Consolation

/// A fake engine whose pictures are the samples a test sends.
@Observable
private final class TappedEngine: PlaybackEngine, FrameTapping {
    var state: PlaybackState = .playing
    var streamInfo = PlaybackStreamInfo()
    let displayLayer = CALayer()
    let displayView = PlatformView(frame: .zero)
    var isMuted = false
    var automaticGain: Float = 1
    @ObservationIgnored private(set) var taps: [AsyncStream<FrameTapSample>.Continuation] = []

    func start() {}
    func pause() {}
    func resume() {}
    func stop() { taps.forEach { $0.finish() } }

    func frameTap(_ request: FrameTapRequest) -> AsyncStream<FrameTapSample> {
        let (stream, continuation) = AsyncStream<FrameTapSample>.makeStream()
        taps.append(continuation)
        return stream
    }

    func latestFrame() async -> CVPixelBuffer? { nil }

    /// A flat picture (no logo in it) at `seconds`, to the newest tap.
    func sendFlatPicture(at seconds: Double) {
        let patch = LumaPatch(rect: CGRect(x: 96, y: 36, width: 16, height: 12), width: 16, height: 6,
                              bytes: Data(repeating: 90, count: 96))
        taps.last?.yield(FrameTapSample(presentationTime: CMTime(seconds: seconds, preferredTimescale: 90_000),
                                        frameSize: CGSize(width: 1280, height: 720), patches: [patch]))
    }
}

@MainActor
@Suite("Logo Watch controller")
struct LogoWatchControllerTests {
    private final class Setup {
        var engines: [TappedEngine] = []
        let store = LogoWatchStore(documents: DefaultsDocumentStore(defaults: TestDefaults.make()))
        private(set) lazy var session = PlayerSession(
            preferences: PlaybackPreferences(defaults: TestDefaults.make())) { _, _, _ in
            let engine = TappedEngine()
            self.engines.append(engine)
            return engine
        }
        private(set) lazy var controller = LogoWatchController(session: session, store: store)
    }

    private static func channel(_ number: String) -> LiveChannel {
        LiveChannel(key: "tvch:Antenna:\(number)", guideNumber: number, name: "K\(number)",
                    streamURL: URL(string: "http://192.0.2.10:5004/auto/v\(number)")!, isHD: true, favorite: .none)
    }

    private static func key(_ number: String) -> String {
        LogoWatchStore.key(for: .channel(channel(number)))
    }

    @Test func aSavedWatchIsTurnedAroundAndItsLogosUncheckedWithoutDetecting() async throws {
        let setup = Setup()
        let templates = [LogoWatchStoreTests.template(), LogoWatchStoreTests.template()]
        setup.store.save(templates.map {
            var template = $0
            template.polarity = .muteWhenPresent
            return template
        }, for: Self.key("9.1"))
        let list = [Self.channel("9.1")]
        setup.session.play(list[0], within: list)

        setup.controller.edit()
        #expect(await waitUntil { setup.controller.phase != .idle })
        guard case .choosing(let selection) = setup.controller.phase else {
            Issue.record("the picker shows the saved logos")
            return
        }
        #expect(selection.isEdit)
        #expect(selection.choices.map(\.id) == templates.map(\.id))
        #expect(selection.chosen == Set(templates.map(\.id)))
        #expect(selection.polarity == .muteWhenPresent)
        #expect(setup.engines[0].taps.isEmpty, "no pictures are read")

        setup.controller.choose([templates[1].id], polarity: .muteWhenAbsent)
        let saved = try #require(setup.store.watch(for: Self.key("9.1")))
        #expect(saved.templates.map(\.id) == templates.map(\.id), "the unchecked logo is kept")
        #expect(saved.activeTemplates.map(\.id) == [templates[1].id])
        #expect(saved.polarity == .muteWhenAbsent)
        #expect(setup.controller.phase == .idle)

        // The unchecked logo comes back unchecked.
        setup.controller.edit()
        #expect(await waitUntil { setup.controller.phase != .idle })
        guard case .choosing(let again) = setup.controller.phase else {
            Issue.record("the picker shows the saved logos again")
            return
        }
        #expect(again.chosen == [templates[1].id])
        #expect(again.polarity == .muteWhenAbsent)
    }

    /// "Mark a Logo by Hand" stays by hand: no search runs, and what a search found before makes way.
    @Test func markingALogoByHandOffersOnlyLogosMarkedByHand() async throws {
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "ConsolationTestLogoWatch")
        defer { defaults.removeObject(forKey: "ConsolationTestLogoWatch") }
        let setup = Setup()
        let found = [LogoWatchStoreTests.template(), LogoWatchStoreTests.template()]
        setup.store.save(found, for: Self.key("9.1"))
        let list = [Self.channel("9.1")]
        setup.session.play(list[0], within: list)

        setup.controller.drawBox()
        #expect(setup.controller.phase == .framing)
        #expect(setup.controller.isManual)
        setup.controller.useBox(CGRect(x: 0.7, y: 0.7, width: 0.2, height: 0.2))
        #expect(await waitUntil {
            if case .choosing = setup.controller.phase { return true }
            return false
        })
        guard case .choosing(let selection) = setup.controller.phase else { return }
        #expect(selection.isManual)
        #expect(selection.choices.count == 1, "only the logo in the box, none the detector found")
        let marked = selection.choices[0].id
        setup.controller.choose([marked], polarity: .muteWhenAbsent)
        let saved = try #require(setup.store.watch(for: Self.key("9.1")))
        #expect(saved.templates.map(\.id) == [marked], "the detected logos made way")
        #expect(saved.drawn == [marked])

        // A second logo marked by hand joins the first.
        setup.controller.drawBox()
        setup.controller.useBox(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2))
        #expect(await waitUntil {
            if case .choosing = setup.controller.phase { return true }
            return false
        })
        guard case .choosing(let both) = setup.controller.phase else { return }
        #expect(both.choices.count == 2)
        #expect(both.choices.map(\.id).contains(marked))
        #expect(both.polarity == .muteWhenAbsent)
        setup.controller.cancelDetection()

        // Apple TV's Play/Pause while the box is drawn uses the box, however it arrives, and never pauses. (Here,
        // not in a test of its own: the stand-in is one flag for the whole process.)
        try await Task.sleep(for: LogoWatchController.playPauseGrace)
        #expect(!setup.controller.takesPlayPause(), "Play/Pause is the player's otherwise")
        setup.controller.drawBox()
        #expect(setup.controller.takesPlayPause())
        #expect(setup.controller.phase != .framing, "the box is used")
        #expect(setup.controller.takesPlayPause(), "the same press arriving again right after is still the box's")
    }

    @Test func aTileInABreakStaysSilentWhenTheSoundComesBackToIt() async throws {
        let setup = Setup()
        setup.store.save([LogoWatchStoreTests.template()], for: Self.key("9.1"))
        let list = ["2.1", "9.1"].map(Self.channel)
        setup.session.play(list[0], within: list)
        setup.controller.start()
        await setup.session.addToMultiView(.channel(list[1]), channels: list)
        let watched = setup.engines[1]
        let tiles = setup.session.multiView.tiles.map(\.id)
        #expect(await waitUntil { watched.taps.count == 1 }, "the tile with a watch is read")
        #expect(setup.engines[0].taps.isEmpty, "the tile without one is not")

        // The logo is gone for two seconds: the tile goes silent.
        for index in 0...4 { watched.sendFlatPicture(at: Double(index) / 2) }
        #expect(await waitUntil { watched.automaticGain == 0 })
        #expect(setup.controller.mutedTiles == [tiles[1]])

        // Focus (and with it the sound) leaves the tile and comes back: its watch and its silence stay.
        #expect(setup.session.multiView.focus(tile: tiles[0]))
        watched.sendFlatPicture(at: 2.5)
        try await Task.sleep(for: .milliseconds(100))
        #expect(setup.session.multiView.focus(tile: tiles[1]))
        try await Task.sleep(for: .milliseconds(100))
        #expect(watched.taps.count == 1, "the watch was not started over")
        #expect(watched.automaticGain == 0)
        #expect(setup.controller.mutedTiles == [tiles[1]])

        // Turning the watch off brings the sound back at once.
        setup.store.setEnabled(false, for: Self.key("9.1"))
        #expect(await waitUntil { watched.automaticGain == 1 })
        #expect(setup.controller.mutedTiles.isEmpty)

        // Removing it forgets the logos of the tile that has focus, and of no other.
        setup.store.save([LogoWatchStoreTests.template()], for: Self.key("2.1"))
        #expect(setup.controller.hasSavedWatch)
        setup.controller.removeWatch()
        #expect(!setup.controller.hasSavedWatch)
        #expect(setup.store.watch(for: Self.key("9.1")) == nil)
        #expect(setup.store.watch(for: Self.key("2.1")) != nil)
    }
}
