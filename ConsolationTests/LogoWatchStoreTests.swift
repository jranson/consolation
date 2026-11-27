//
//  LogoWatchStoreTests.swift
//  ConsolationTests
//
//  What Logo Watch saves: logos per channel or stream, kept when a watch is turned off, and never a stream's
//  address itself.
//

import CoreGraphics
import Foundation
import PlaybackKit
import Testing
@testable import Consolation

@MainActor
@Suite("Logo Watch store")
struct LogoWatchStoreTests {
    static func template() -> LogoTemplate {
        LogoTemplate(rect: CGRect(x: 100, y: 40, width: 8, height: 4),
                     learnedFrameSize: CGSize(width: 1280, height: 720),
                     horizontal: [UInt8](repeating: 1, count: 16), vertical: [UInt8](repeating: 0, count: 16),
                     learnedMedianContrast: 0.5)
    }

    @Test func aWatchTurnedOffKeepsItsLogosForTheNextLaunch() {
        let documents = DefaultsDocumentStore(defaults: TestDefaults.make())
        let store = LogoWatchStore(documents: documents)
        let template = Self.template()
        store.save([template], for: "channel:tvch:Antenna:9.1")
        #expect(store.watch(for: "channel:tvch:Antenna:9.1")?.isEnabled == true)
        store.setEnabled(false, for: "channel:tvch:Antenna:9.1")

        let next = LogoWatchStore(documents: documents)
        let watch = next.watch(for: "channel:tvch:Antenna:9.1")
        #expect(watch?.isEnabled == false)
        #expect(watch?.templates == [template])
        next.setEnabled(true, for: "channel:tvch:Antenna:9.1")
        #expect(LogoWatchStore(documents: documents).watch(for: "channel:tvch:Antenna:9.1")?.isEnabled == true)
        next.remove("channel:tvch:Antenna:9.1")
        #expect(LogoWatchStore(documents: documents).watches.isEmpty)
    }

    @Test func anUncheckedLogoIsKeptButNotWatched() throws {
        let documents = DefaultsDocumentStore(defaults: TestDefaults.make())
        let store = LogoWatchStore(documents: documents)
        let templates = [Self.template(), Self.template()]
        store.save(templates, inactive: [templates[0].id], for: "channel:tvch:Antenna:9.1")

        let watch = try #require(LogoWatchStore(documents: documents).watch(for: "channel:tvch:Antenna:9.1"))
        #expect(watch.templates == templates)
        #expect(watch.activeTemplates == [templates[1]])
        #expect(watch.polarity == .muteWhenAbsent)
    }

    @Test func aWatchSavedBeforeLogosCouldBeUncheckedStillLoads() throws {
        let template = Self.template()
        let old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(template))
        let saved = try JSONSerialization.data(withJSONObject: ["templates": [old], "isEnabled": true,
                                                                "savedAt": 0.0])
        let watch = try JSONDecoder().decode(LogoWatchStore.Watch.self, from: saved)
        #expect(watch.activeTemplates == [template])
    }

    @Test func aStreamIsSavedUnderAHashWithoutItsQuery() throws {
        let plain = try #require(URL(string: "https://media.example/live/news.m3u8"))
        let withToken = try #require(URL(string: "https://user:secret@media.example/live/news.m3u8?token=abc"))
        let other = try #require(URL(string: "https://media.example/live/sports.m3u8"))
        let key = LogoWatchStore.key(for: .url(plain))
        #expect(key == LogoWatchStore.key(for: .url(withToken)))
        #expect(key != LogoWatchStore.key(for: .url(other)))
        #expect(key.hasPrefix("url:"))
        for secret in ["media.example", "news", "abc", "secret"] { #expect(!key.contains(secret)) }
    }

    @Test func theOldestWatchesMakeWayAtCapacity() {
        let store = LogoWatchStore(documents: DefaultsDocumentStore(defaults: TestDefaults.make()), capacity: 3)
        for index in 0..<5 {
            store.save([Self.template()], for: "channel:\(index)")
        }
        #expect(store.watches.count == 3)
        #expect(store.watch(for: "channel:4") != nil)
    }
}
