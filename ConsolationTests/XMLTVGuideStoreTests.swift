//
//  XMLTVGuideStoreTests.swift
//  ConsolationTests
//
//  The XMLTV guide address in Settings › Live TV: what counts as an address, when the document is fetched, how it
//  is kept on disk across launches and read again when the channels change, and how its channels become listings.
//  Nothing leaves the process: downloads are faked into a temporary directory.
//

import Foundation
import HTTPMPEG2Kit
import MediaSourceKit
import Synchronization
import Testing
@testable import Consolation

@MainActor
@Suite("XMLTV guide store", .timeLimit(.minutes(1)))
struct XMLTVGuideStoreTests {
    static let document = Data("""
    <tv>
      <channel id="one"><display-name>9.1</display-name></channel>
      <channel id="two"><display-name>KEEE-DT</display-name></channel>
      <programme start="20261121200000 +0000" stop="20261121210000 +0000" channel="one"><title>Show</title></programme>
      <programme start="20261121200000 +0000" stop="20261121210000 +0000" channel="two"><title>News</title></programme>
    </tv>
    """.utf8)
    static let eight = Date(timeIntervalSince1970: 1_795_291_200)

    /// Counts the downloads and what they sent, from whatever thread they run on.
    nonisolated final class Asked: Sendable {
        private let sent = Mutex<[RemoteFileValidators?]>([])
        var count: Int { sent.withLock { $0.count } }
        var last: RemoteFileValidators?? { sent.withLock { $0.last } }

        func note(_ validators: RemoteFileValidators?) {
            sent.withLock { $0.append(validators) }
        }
    }

    /// One fake server and the place a store keeps its files, shared by the stores of a test (launches).
    final class Setup {
        let defaults: UserDefaults
        let directory = URL.temporaryDirectory.appending(path: "XMLTVGuideStoreTests-\(UUID().uuidString)")
        let asked = Asked()
        var reply: Result<Data, RemoteDocumentError> = .success(XMLTVGuideStoreTests.document)
        var lineup = [("9.1", "TEST"), ("4.1", "KEEE-HD")].map {
            XMLTVGuide.LineupChannel(key: ChannelKey(source: "Antenna", guideNumber: $0), name: $1)
        }

        init() {
            let name = "XMLTVGuideStoreTests-\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: name) ?? .standard
            defaults.removePersistentDomain(forName: name)
        }

        /// A store as a launch makes it.
        func store() -> XMLTVGuideStore {
            let asked = asked
            let reply = reply
            let store = XMLTVGuideStore(defaults: defaults, directory: directory) { _, file, validators in
                asked.note(validators)
                if validators?.etag == "v1" { return .notModified }
                try reply.get().write(to: file)
                return .downloaded(RemoteFileValidators(etag: "v1"))
            }
            store.lineup = { [unowned self] in lineup }
            return store
        }
    }

    @Test func onlyHTTPAddressesCount() {
        #expect(XMLTVGuideStore.url(from: " guide.example/tv.xml ")?.absoluteString == "http://guide.example/tv.xml")
        #expect(XMLTVGuideStore.url(from: "https://guide.example/tv.xml")?.scheme == "https")
        #expect(XMLTVGuideStore.url(from: "file:///etc/passwd") == nil)
        #expect(XMLTVGuideStore.url(from: "") == nil)
    }

    @Test func withoutAnAddressNothingIsAsked() async {
        let setup = Setup()
        let store = setup.store()
        #expect(await store.windows(from: Self.eight, to: Self.eight.addingTimeInterval(3600)).isEmpty)
        #expect(setup.asked.last == nil)
        #expect(store.status == .idle)
    }

    @Test func theDocumentIsFetchedOnceAndKeptForTheNextLaunch() async throws {
        let setup = Setup()
        setup.reply = .success(Self.shifted(to: .now))
        let store = setup.store()
        store.address = "guide.example/tv.xml"
        let windows = await store.windows(from: .now, to: .now.addingTimeInterval(3600))
        let listings = try #require(windows.first?.listings)
        #expect(listings.compactMap(\.channel?.guideNumber) == ["4.1", "9.1"])
        guard case .loaded(_, 2, 2) = store.status else {
            Issue.record("not loaded: \(store.status)")
            return
        }
        _ = await store.windows(from: .now, to: .now.addingTimeInterval(3600))
        #expect(setup.asked.count == 1)
        try await Task.sleep(for: .milliseconds(200))

        // The next launch reads what was kept and asks nothing.
        let next = setup.store()
        #expect(await next.windows(from: .now, to: .now.addingTimeInterval(3600)).first?.listings.count == 2)
        #expect(setup.asked.count == 1)
        // Read Now asks conditionally; "not modified" keeps the copy.
        await next.refresh(force: true)
        #expect(setup.asked.count == 2)
        #expect(setup.asked.last == RemoteFileValidators(etag: "v1"))
        guard case .loaded(_, 2, _) = next.status else {
            Issue.record("not loaded: \(next.status)")
            return
        }
    }

    @Test func newChannelsReadTheKeptCopyAgain() async {
        let setup = Setup()
        setup.reply = .success(Self.shifted(to: .now))
        let store = setup.store()
        store.address = "guide.example/tv.xml"
        _ = await store.windows(from: .now, to: .now.addingTimeInterval(3600))
        setup.lineup.removeAll { $0.key.guideNumber == "9.1" }
        let windows = await store.windows(from: .now, to: .now.addingTimeInterval(3600))
        #expect(windows.first?.listings.compactMap(\.channel?.guideNumber) == ["4.1"])
        #expect(setup.asked.count == 1)
    }

    @Test func aNewAddressForgetsTheOldDocument() async {
        let setup = Setup()
        setup.reply = .success(Self.shifted(to: .now))
        let store = setup.store()
        store.address = "guide.example/tv.xml"
        _ = await store.windows(from: .now, to: .now.addingTimeInterval(3600))
        store.address = "guide.example/other.xml"
        #expect(store.status == .idle)
        let document = XMLTVGuideStore.documentURL(in: setup.directory)
        #expect(!FileManager.default.fileExists(atPath: document.path(percentEncoded: false)))
    }

    @Test func aFailureIsExplainedAndNotRetriedUntilAsked() async {
        let setup = Setup()
        setup.reply = .failure(.status(404, nil))
        let store = setup.store()
        store.address = "http://guide.example/missing.xml"
        let end = Self.eight.addingTimeInterval(3600)
        #expect(await store.windows(from: Self.eight, to: end).isEmpty)
        #expect(store.status == .failed("The address answered HTTP 404."))
        _ = await store.windows(from: Self.eight, to: end)
        #expect(setup.asked.count == 1)
    }

    /// The document with its programmes moved to start at the half-hour before `date`.
    static func shifted(to date: Date) -> Data {
        let start = Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 1800).rounded(.down) * 1800)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        func format(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            return String(format: "%04d%02d%02d%02d%02d00", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                          parts.hour ?? 0, parts.minute ?? 0)
        }
        let text = (String(bytes: document, encoding: .utf8) ?? "")
            .replacingOccurrences(of: "20261121200000", with: format(start))
            .replacingOccurrences(of: "20261121210000", with: format(start.addingTimeInterval(3600)))
        return Data(text.utf8)
    }
}
