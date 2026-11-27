//
//  LogoWatchStore.swift
//  Consolation
//
//  The logos Logo Watch has learned, per channel or stream, and whether each watch is on. A watch that is turned
//  off keeps its logos, and a logo that is unchecked stays in the list, so either can be changed later without
//  detecting anew. Only edge masks and boxes are saved, never a picture; a stream address is saved as a hash
//  without its query, which can carry tokens.
//

import CryptoKit
import Foundation
import MediaSourceKit
import Observation
import PlaybackKit

@Observable
final class LogoWatchStore {
    /// One channel's or stream's watch.
    nonisolated struct Watch: Codable, Equatable, Sendable {
        /// Every logo found or drawn for it, checked or not.
        var templates: [LogoTemplate]
        var isEnabled = true
        var savedAt = Date.now
        /// The logos that are unchecked: kept, but not watched for.
        var inactive: Set<UUID>?
        /// The logos marked by hand ("Mark a Logo by Hand"), not found by the detector.
        var drawn: Set<UUID>?

        /// The logos watched for.
        var activeTemplates: [LogoTemplate] {
            templates.filter { inactive?.contains($0.id) != true }
        }

        /// When the watch mutes (its logos share one answer).
        var polarity: LogoTemplate.Polarity? { templates.first?.polarity }
    }

    private static let documentName = "logo-watch"
    #if os(tvOS)
    /// Apple TV keeps its documents in UserDefaults, which is small: the oldest watches make way.
    static let capacity = 30
    #else
    static let capacity = 500
    #endif

    private let documents: any DocumentStore
    private let capacity: Int
    private(set) var watches: [String: Watch]

    init(documents: any DocumentStore = DocumentStores.platformDefault(), capacity: Int = LogoWatchStore.capacity) {
        self.documents = documents
        self.capacity = capacity
        watches = documents.load([String: Watch].self, named: Self.documentName) ?? [:]
    }

    func watch(for key: String?) -> Watch? {
        key.flatMap { watches[$0] }
    }

    /// Saves the logos for `key` (all of them, with the unchecked ones in `inactive` and those marked by hand in
    /// `drawn`), replacing what it had, and turns its watch on.
    func save(_ templates: [LogoTemplate], inactive: Set<UUID> = [], drawn: Set<UUID> = [], for key: String) {
        watches[key] = Watch(templates: templates, inactive: inactive.isEmpty ? nil : inactive,
                             drawn: drawn.isEmpty ? nil : drawn)
        while watches.count > capacity, let oldest = watches.min(by: { $0.value.savedAt < $1.value.savedAt }) {
            watches[oldest.key] = nil
        }
        persist()
    }

    func setEnabled(_ isEnabled: Bool, for key: String) {
        guard watches[key] != nil, watches[key]?.isEnabled != isEnabled else { return }
        watches[key]?.isEnabled = isEnabled
        persist()
    }

    func remove(_ key: String) {
        guard watches.removeValue(forKey: key) != nil else { return }
        persist()
    }

    private func persist() {
        documents.save(watches.isEmpty ? nil : watches, named: Self.documentName)
    }

    /// What a playing item's watch is saved under: a channel by its lineup key (so two tuners on one antenna share
    /// it), a stream address by a hash of its scheme, host and path, a library item by its ID.
    nonisolated static func key(for item: PlayingItem) -> String {
        switch item {
        case .channel(let channel): return "channel:\(channel.key)"
        case .media(let media): return "media:\(media.item.cardID)"
        case .url(let url):
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            parts?.query = nil
            parts?.fragment = nil
            parts?.user = nil
            parts?.password = nil
            let text = parts?.string ?? url.path(percentEncoded: true)
            let digest = SHA256.hash(data: Data(text.utf8))
            return "url:" + digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        }
    }
}
