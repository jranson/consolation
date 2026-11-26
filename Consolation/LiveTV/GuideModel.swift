//
//  GuideModel.swift
//  Consolation
//
//  The guide behind the Live TV grid: about 12 hours of programmes per channel, from the guide providers the user
//  has (today a library server that carries the tuner's channels), and the presses that record one. It asks only
//  while the Live TV pane shows, and only the servers the user added.
//

import Foundation
import HTTPMPEG2Kit
import MediaSourceKit
import Observation

@Observable
final class GuideModel {
    /// Where the guide comes from and who records, injected (the registry's sources, or a stand-in for UI tests).
    struct Provider {
        /// Every provider's window for a stretch of time, the preferred provider first.
        var windows: @MainActor (Date, Date) async -> [GuideWindow]
        var record: @MainActor (SourceID, String, UUID) async throws -> RecordingStatus
        var recordSeries: @MainActor (SourceID, String, UUID) async throws -> RecordingStatus?
        /// Stops or cancels a recording, by its ID.
        var cancel: @MainActor (SourceID, String, UUID) async throws -> Void
    }

    /// How much the grid can show from now on.
    static let span: TimeInterval = 12 * 3600
    static let refreshInterval: TimeInterval = 600

    /// Each channel's schedule, by its channel key in lower case.
    private(set) var listings: [String: GuideListing] = [:]
    /// The start of the window `listings` cover.
    private(set) var windowStart: Date?
    /// A press is being sent.
    private(set) var isSending = false
    /// Why a press didn't work, for an alert.
    var problem: RecordingController.Problem?

    @ObservationIgnored private let provider: Provider
    @ObservationIgnored private var isFollowing = false
    @ObservationIgnored private var pendingReload: Task<Void, Never>?

    init(provider: Provider) {
        self.provider = provider
    }

    var hasData: Bool { !listings.isEmpty }

    /// The half-hours the grid can step through.
    static var slotCount: Int { Int(span / GuideTimeSlots.slotLength) }

    func listing(for channel: LiveChannel) -> GuideListing? {
        listings[channel.key.lowercased()]
    }

    /// What is on a channel (by its key) at `date`, when the guide knows.
    func airing(on channelKey: String, at date: Date) -> GuideAiring? {
        listings[channelKey.lowercased()]?.airing(at: date)
    }

    /// What is on a provider's own live channel (a library server's) at `date`, when the guide knows.
    func airing(onItem item: MediaItemID, at date: Date) -> GuideAiring? {
        listings.values.first { $0.item == item }?.airing(at: date)
    }

    // MARK: - Reading

    /// Keeps the guide current while the Live TV pane shows, until cancelled: a read now, then every ten minutes and
    /// whenever the clock passes a half-hour (the window moves on).
    func follow() async {
        isFollowing = true
        defer { isFollowing = false }
        while !Task.isCancelled {
            await load(at: .now)
            try? await Task.sleep(for: .seconds(Self.delay(after: .now)))
        }
    }

    /// The wait until the next read: the next half-hour (plus a second), at most the refresh interval.
    static func delay(after date: Date, calendar: Calendar = .current) -> TimeInterval {
        let slot = GuideTimeSlots.slots(containing: date, count: 1, calendar: calendar).first ?? date
        let untilNext = slot.addingTimeInterval(GuideTimeSlots.slotLength).timeIntervalSince(date) + 1
        return min(max(untilNext, 5), refreshInterval)
    }

    /// Reads the window that starts with the half-hour containing `now`.
    func load(at now: Date, calendar: Calendar = .current) async {
        guard let start = GuideTimeSlots.slots(containing: now, count: 1, calendar: calendar).first else { return }
        let windows = await provider.windows(start, start.addingTimeInterval(Self.span))
        guard !Task.isCancelled else { return }
        var merged: [String: GuideListing] = [:]
        // The first provider that lists a channel wins.
        for window in windows {
            for listing in window.listings {
                guard let key = listing.channel?.stringValue.lowercased(), merged[key] == nil else { continue }
                merged[key] = listing
            }
        }
        if merged != listings { listings = merged }
        windowStart = start
    }

    /// A library server said something changed: the guide, or a recording (the grid's red dots).
    func changed(_ change: LibraryChange) {
        guard isFollowing else { return }
        switch change {
        case .guide, .recording:
            reloadSoon()
        case .following, .library:
            break
        }
    }

    /// A provider on this device has new programmes (the over-the-air guide).
    func dataChanged() {
        if isFollowing { reloadSoon() }
    }

    /// One read for a burst of events.
    private func reloadSoon() {
        guard pendingReload == nil else { return }
        pendingReload = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            self?.pendingReload = nil
            await self?.load(at: .now)
        }
    }

    // MARK: - Presses

    /// Records an airing from its start.
    func record(_ airing: GuideAiring, on channel: LiveChannel) async {
        await send(channel) { [provider] source, key in
            guard let handle = airing.recordHandle else { throw RecordingFailure.programNotFound(nil) }
            let made = try await provider.record(source, handle, key)
            self.mark(airing, on: channel, recording: made.state.isActive ? made.id : nil)
        }
    }

    /// Records every episode of an airing's series.
    func recordSeries(_ airing: GuideAiring, on channel: LiveChannel) async {
        await send(channel) { [provider] source, key in
            guard let handle = airing.recordHandle else { throw RecordingFailure.programNotFound(nil) }
            if let made = try await provider.recordSeries(source, handle, key), made.state.isActive {
                self.mark(airing, on: channel, recording: made.id)
            }
        }
    }

    /// Stops an airing's recording under way, or cancels its scheduled one.
    func cancelRecording(of airing: GuideAiring, on channel: LiveChannel) async {
        guard let recording = airing.recordingID else { return }
        await send(channel) { [provider] source, key in
            do {
                try await provider.cancel(source, recording, key)
            } catch RecordingFailure.alreadyFinished {
                // Nothing left to stop.
            }
            self.mark(airing, on: channel, recording: nil)
        }
    }

    /// One press: a key of its own, one retry with the same key when the request failed outright, then the guide
    /// read again.
    private func send(_ channel: LiveChannel, _ request: @escaping (SourceID, UUID) async throws -> Void) async {
        guard !isSending, let source = listing(for: channel)?.item?.source else { return }
        isSending = true
        defer { isSending = false }
        let key = UUID()
        do {
            do {
                try await request(source, key)
            } catch RecordingFailure.failed {
                try await Task.sleep(for: .seconds(1))
                try await request(source, key)
            }
        } catch let failure as RecordingFailure {
            problem = RecordingController.problem(for: failure)
        } catch {
            return
        }
        await load(at: .now)
    }

    /// Shows a press's result before the next read confirms it.
    private func mark(_ airing: GuideAiring, on channel: LiveChannel, recording: String?) {
        let key = channel.key.lowercased()
        guard var listing = listings[key],
              let index = listing.airings.firstIndex(where: { $0.id == airing.id }) else { return }
        listing.airings[index].recordingID = recording
        listings[key] = listing
    }
}
