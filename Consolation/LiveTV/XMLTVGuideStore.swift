//
//  XMLTVGuideStore.swift
//  Consolation
//
//  A guide the user points Live TV at: the address of an XMLTV document (Settings › Live TV), plain or gzipped, of
//  any size up to `maxFileBytes`. It is fetched only while the Live TV pane shows, at most every twelve hours, from
//  that address and nowhere else, and asked for conditionally (ETag, Last-Modified) once a copy is kept. The
//  document is kept on disk (Caches) with the part of it that matches the user's channels, so a relaunch needs no
//  request; when the channels change, the kept document is read again instead of fetched. Fetching and parsing run
//  off the main actor.
//

import Foundation
import HTTPMPEG2Kit
import MediaSourceKit
import Observation

@Observable
final class XMLTVGuideStore {
    enum Status: Equatable {
        /// No address, or not read yet.
        case idle
        case loading
        /// `channels` is how many of the user's channels the document matched.
        case loaded(readAt: Date, channels: Int, programmes: Int)
        case failed(String)
    }

    /// Fetches `url` into a file; tests inject one.
    typealias Download = @Sendable (URL, URL, RemoteFileValidators?) async throws -> RemoteFileDownload

    /// What is kept beside the document: when it was read, its version, and what it says about the user's channels.
    nonisolated struct Saved: Codable, Equatable {
        var address: String
        var readAt: Date
        var validators: RemoteFileValidators?
        /// The channels it was matched against (`XMLTVGuideStore.signature`).
        var lineup: [String]
        /// The programmes kept end before this.
        var keptUntil: Date
        var guide: XMLTVGuide
    }

    static let storageKey = AppIdentifier.scoped("liveTV.xmltvAddress")
    static let refreshInterval: TimeInterval = 12 * 3600
    static let maxFileBytes = 512 << 20
    /// Programmes are kept from a little before now to a day and a half ahead.
    static let keptBehind: TimeInterval = 3 * 3600
    static let keptAhead: TimeInterval = 36 * 3600

    /// What the user typed; saved as typed. A new address forgets the old document.
    var address: String {
        didSet {
            guard address != oldValue else { return }
            defaults.set(address, forKey: Self.storageKey)
            saved = nil
            status = .idle
            // Two removals, done before a read of the new address can write its own copy.
            Self.remove(in: directory)
        }
    }

    /// The user's tuner channels, to match the document's against (Live TV's lineup).
    @ObservationIgnored var lineup: () -> [XMLTVGuide.LineupChannel] = { [] }

    private(set) var status = Status.idle

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let download: Download
    @ObservationIgnored private var saved: Saved?
    @ObservationIgnored private var hasRestored = false

    /// - Parameters:
    ///   - directory: where the document and what was read from it are kept.
    ///   - download: fetches the document; tests inject one.
    init(defaults: UserDefaults = .standard, directory: URL = XMLTVGuideStore.defaultDirectory,
         download: Download? = nil) {
        self.defaults = defaults
        self.directory = directory
        self.download = download ?? { url, file, validators in
            try await RemoteFileDownloader().download(url, to: file, validators: validators,
                                                      maxBytes: XMLTVGuideStore.maxFileBytes)
        }
        address = defaults.string(forKey: Self.storageKey) ?? ""
    }

    /// Caches/<bundle ID>/guide. The system may purge it; the document is then fetched again.
    static var defaultDirectory: URL {
        URL.cachesDirectory.appending(path: AppIdentifier.bundleID, directoryHint: .isDirectory)
            .appending(path: "guide", directoryHint: .isDirectory)
    }

    /// The address as a URL: http or https only; a bare host gets `http://`.
    var url: URL? {
        Self.url(from: address)
    }

    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "http://" + trimmed
        guard let url = URL(string: withScheme), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host()?.isEmpty == false else { return nil }
        return url
    }

    /// The guide's listings for the user's channels, reading the document first when it is due.
    func windows(from start: Date, to end: Date) async -> [GuideWindow] {
        await refresh(force: false)
        guard let saved, saved.address == address else { return [] }
        let window = saved.guide.window(from: start, to: end)
        return window.listings.isEmpty ? [] : [window]
    }

    /// Fetches the document when it was never read, was read more than twelve hours ago, or `force` says so; reads
    /// the kept copy again when the channels changed or what was kept runs out within a day.
    func refresh(force: Bool) async {
        guard let url, status != .loading else { return }
        await restore()
        if !force, case .failed = status { return }
        let now = Date.now
        let channels = lineup()
        let signature = Self.signature(channels)
        let current = saved.flatMap { $0.address == address ? $0 : nil }
        let isFresh = current.map { now.timeIntervalSince($0.readAt) < Self.refreshInterval } ?? false
        if !force, isFresh, let current {
            // Before the lineup is known (Live TV not read yet), keep what was matched before.
            let isMatched = current.lineup == signature || channels.isEmpty
            if isMatched, current.keptUntil.timeIntervalSince(now) > 24 * 3600 {
                status = Self.loaded(current)
                return
            }
        }
        status = .loading
        do {
            let read = try await read(url, current: force || !isFresh ? nil : current, saved: current,
                                      channels: channels, now: now)
            guard url == self.url else { return }
            saved = read
            status = Self.loaded(read)
            let directory = directory
            Task { await Self.write(read, in: directory) }
        } catch {
            guard url == self.url else { return }
            status = .failed(Self.message(for: error))
        }
    }

    /// Fetches the document unless `current` is still fresh, then matches it to `channels`.
    private func read(_ url: URL, current: Saved?, saved: Saved?, channels: [XMLTVGuide.LineupChannel],
                      now: Date) async throws -> Saved {
        let document = Self.documentURL(in: directory)
        var readAt = current?.readAt ?? now
        var validators = saved?.validators
        let hasCopy = saved != nil && FileManager.default.fileExists(atPath: document.path(percentEncoded: false))
        if current == nil || !hasCopy {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let result = try await download(url, document, hasCopy ? validators : nil)
            readAt = now
            if case .downloaded(let fresh) = result { validators = fresh }
        }
        let guide = try await Self.parse(document, channels: channels, from: now.addingTimeInterval(-Self.keptBehind),
                                         to: now.addingTimeInterval(Self.keptAhead))
        return Saved(address: address, readAt: readAt, validators: validators, lineup: Self.signature(channels),
                     keptUntil: now.addingTimeInterval(Self.keptAhead), guide: guide)
    }

    /// What was kept from an earlier launch, once.
    private func restore() async {
        guard !hasRestored else { return }
        hasRestored = true
        guard saved == nil, let kept = await Self.load(in: directory), kept.address == address else { return }
        saved = kept
    }

    /// The channels as compared between reads.
    static func signature(_ channels: [XMLTVGuide.LineupChannel]) -> [String] {
        channels.map { "\($0.key.stringValue)|\($0.name)" }.sorted()
    }

    private static func loaded(_ saved: Saved) -> Status {
        .loaded(readAt: saved.readAt, channels: saved.guide.matches.count, programmes: saved.guide.programmeCount)
    }

    nonisolated static func documentURL(in directory: URL) -> URL {
        directory.appending(path: "xmltv-document", directoryHint: .notDirectory)
    }

    nonisolated static func savedURL(in directory: URL) -> URL {
        directory.appending(path: "xmltv-guide.json", directoryHint: .notDirectory)
    }

    @concurrent
    private nonisolated static func parse(_ file: URL, channels: [XMLTVGuide.LineupChannel], from start: Date,
                                          to end: Date) async throws -> XMLTVGuide {
        try XMLTVGuide(contentsOf: file, lineup: channels, from: start, to: end)
    }

    @concurrent
    private nonisolated static func load(in directory: URL) async -> Saved? {
        guard let data = try? Data(contentsOf: savedURL(in: directory)) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    @concurrent
    private nonisolated static func write(_ saved: Saved, in directory: URL) async {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: savedURL(in: directory), options: .atomic)
    }

    private static func remove(in directory: URL) {
        try? FileManager.default.removeItem(at: documentURL(in: directory))
        try? FileManager.default.removeItem(at: savedURL(in: directory))
    }

    static func message(for error: any Error) -> String {
        switch error as? RemoteDocumentError {
        case .status(let code, _): String(localized: "The address answered HTTP \(code).")
        case .tooLarge: String(localized: "The guide is too large to read.")
        case .unreachable(let message): message
        case .malformed: String(localized: "That address isn't an XMLTV guide.")
        case nil: error.localizedDescription
        }
    }
}
