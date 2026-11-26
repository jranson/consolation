import Foundation
import HTTPMPEG2Kit

/// `GET /api/v1/guide`: schema.org `BroadcastEvent`s for a window of time.
nonisolated struct BullpenGuideWindow: Decodable {
    var events: [BullpenAiring]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        events = container.array("events", of: BullpenAiringElement.self).map(\.airing)
    }
}

extension BullpenClient {
    /// A guide read: the airings, or nil when the server says the window hasn't changed since `etag`.
    nonisolated struct GuideReply: Sendable {
        var events: [BullpenAiring]?
        var etag: String?
    }

    /// The most one request may span.
    static let maxGuideSpan: TimeInterval = 24 * 3600

    /// The guide between `start` and `end` (at most 24 hours), for every channel. With `etag`, a conditional
    /// request: an unchanged window comes back without a body.
    @concurrent
    func guide(at url: URL, from start: Date, to end: Date, etag: String?) async throws -> GuideReply {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw RemoteDocumentError.malformed(url.absoluteString)
        }
        let last = min(end, start.addingTimeInterval(Self.maxGuideSpan))
        components.queryItems = (components.queryItems ?? []) + [
            URLQueryItem(name: "start", value: start.formatted(.iso8601)),
            URLQueryItem(name: "end", value: last.formatted(.iso8601))
        ]
        guard let windowURL = components.url else { throw RemoteDocumentError.malformed(url.absoluteString) }
        let headers = etag.map { ["If-None-Match": $0] } ?? [:]
        let response = try await fetcher.send(RemoteRequest(method: "GET", url: windowURL, headers: headers))
        if response.status == 304 { return GuideReply(events: nil, etag: etag) }
        guard response.isSuccess else { throw RemoteDocumentError.status(response.status, response.problem) }
        guard let window = try? JSONDecoder().decode(BullpenGuideWindow.self, from: response.body) else {
            throw RemoteDocumentError.malformed("BullpenGuideWindow")
        }
        return GuideReply(events: window.events, etag: response.headers["etag"])
    }
}

/// The guide of a Bullpen server: every shown channel's airings, with the handles that record them. A window read
/// before is kept with its `ETag`, so asking again for the same window is a conditional request.
extension BullpenSource {
    /// The last window read.
    struct CachedGuide {
        var start: Date
        var end: Date
        var etag: String?
        var events: [BullpenAiring]
    }

    public func guide(from start: Date, to end: Date) async throws -> GuideWindow? {
        let catalog = try await currentCatalog()
        guard isOpen(catalog), let url = catalog.url(BullpenVocabulary.guide), end > start else { return nil }
        let last = min(end, start.addingTimeInterval(BullpenClient.maxGuideSpan))
        let known = guideCache.flatMap { $0.start == start && $0.end == last ? $0 : nil }
        let reply = try await client.guide(at: url, from: start, to: last, etag: known?.etag)
        let events = reply.events ?? known?.events ?? []
        guideCache = CachedGuide(start: start, end: last, etag: reply.etag, events: events)
        let channels = try await channels()
        return GuideWindow(start: start, end: last, listings: channels.compactMap { channel in
            let airings = events.filter { $0.channelID == channel.identifier }.map(guideAiring)
            guard !airings.isEmpty else { return nil }
            let key = channel.lineupSource.map { ChannelKey(source: $0, guideNumber: channel.number) }
            return GuideListing(channel: key, item: MediaItemID(source: id, key: channelKey(channel)),
                                airings: airings)
        })
    }

    public func recordSeries(airing handle: String, key: UUID) async throws -> RecordingStatus? {
        guard let handle = BullpenAlternativeHandle(handle: handle), let series = handle.series,
              let url = handle.seriesHref.flatMap(serverURL)
        else { throw RecordingFailure.programNotFound(nil) }
        let scheduled = try await client.createRule(at: url, BullpenRecordingRuleRequest(series: series), key: key)
        forgetChannels()
        guard let program = handle.program,
              let match = scheduled.first(where: { $0.recording.program == program }) else { return nil }
        return recordingStatus(of: match.recording, at: match.url ?? url)
    }

    private func guideAiring(_ airing: BullpenAiring) -> GuideAiring {
        let handle = BullpenAlternativeHandle(airing)
        let start = airing.programme.start.formatted(.iso8601)
        return GuideAiring(id: airing.identifier.map { $0 + "@" + start } ?? start, program: airing.programme,
                           summary: airing.summary, seasonNumber: airing.seasonNumber,
                           episodeNumber: airing.episodeNumber, isNew: airing.isNew,
                           recordHandle: handle?.handle, canRecordSeries: handle?.series != nil,
                           recordingID: airing.recordingHref.flatMap(serverURL)?.absoluteString)
    }
}
