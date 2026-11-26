import Foundation
import HTTPMPEG2Kit

/// Recording on a Bullpen server: what is on a live channel now and its record links (from the channel list's
/// `onNow` and `upNext`), and the calls behind the player's Record menu. Every URL comes from the server's own links
/// and must be on its origin; a recording's id is its resource URL.
extension BullpenSource {
    public func recordingOptions(for itemID: MediaItemID) async throws -> RecordingOptions? {
        guard let (_, airing) = try await airingOnNow(itemID),
              airing.recordHref != nil || airing.recordingHref != nil else { return nil }
        var recording: RecordingStatus?
        if let href = airing.recordingHref, let url = serverURL(href) {
            // An airing on now with a recording is being recorded, even when the recording can't be read.
            let read = try? await client.recording(at: url)
            recording = read.map { status(of: $0, at: url) }
                ?? RecordingStatus(id: url.absoluteString, state: .recording, title: airing.programme.fullTitle)
        }
        return RecordingOptions(program: airing.programme, canRecordProgram: airing.recordHref != nil,
                                canRecordSeries: airing.recordSeriesHref != nil && airing.seriesIdentifier != nil,
                                recording: recording)
    }

    public func record(_ itemID: MediaItemID, from start: RecordingStart, key: UUID) async throws -> RecordingStatus {
        guard let (channel, airing) = try await airingOnNow(itemID), let url = airing.recordHref.flatMap(serverURL)
        else { throw RecordingFailure.programNotFound(nil) }
        let request = BullpenRecordingRequest(channel: channel.identifier, program: airing.identifier,
                                              from: start == .now ? "now" : "program-start")
        do {
            let reply = try await client.createRecording(at: url, request, key: key)
            forgetChannels()
            return status(of: reply.recording, at: reply.url ?? url)
        } catch RecordingFailure.tunerConflict(var conflict) {
            conflict.alternatives = await named(conflict.alternatives)
            throw RecordingFailure.tunerConflict(conflict)
        }
    }

    public func recordAlternative(_ alternativeID: String, key: UUID) async throws -> RecordingStatus {
        guard let handle = BullpenAlternativeHandle(handle: alternativeID), let url = serverURL(handle.href)
        else { throw RecordingFailure.programNotFound(nil) }
        let request = BullpenRecordingRequest(channel: handle.channel, program: handle.program,
                                              from: "program-start")
        let reply = try await client.createRecording(at: url, request, key: key)
        forgetChannels()
        return status(of: reply.recording, at: reply.url ?? url)
    }

    /// The server's channel with a tuner channel's lineup source and guide number.
    public func liveChannel(for channel: ChannelKey) async -> MediaItemID? {
        guard let match = try? await channels().first(where: {
            $0.number == channel.guideNumber
                && ($0.lineupSource ?? "").caseInsensitiveCompare(channel.source) == .orderedSame
        }) else { return nil }
        return MediaItemID(source: id, key: channelKey(match))
    }

    /// Alternatives with their channels' names ("9.1 KDDD"), where the channel list has them.
    private func named(_ alternatives: [RecordingAlternative]) async -> [RecordingAlternative] {
        let channels = (try? await channels()) ?? []
        return alternatives.map { alternative in
            var named = alternative
            if let channelID = BullpenAlternativeHandle(handle: alternative.id)?.channel,
               let channel = channels.first(where: { $0.identifier == channelID }) {
                named.channelName = [channel.number, channel.callSign ?? channel.name]
                    .compactMap(\.self).joined(separator: " ")
            }
            return named
        }
    }

    public func recordSeries(_ itemID: MediaItemID, key: UUID) async throws -> RecordingStatus? {
        guard let (_, airing) = try await airingOnNow(itemID), let series = airing.seriesIdentifier,
              let url = airing.recordSeriesHref.flatMap(serverURL)
        else { throw RecordingFailure.programNotFound(nil) }
        let scheduled = try await client.createRule(at: url, BullpenRecordingRuleRequest(series: series), key: key)
        forgetChannels()
        // The rule's recording of this airing, when it made one now.
        let time = now()
        let match = scheduled.first { reply in
            if let program = airing.identifier, reply.recording.program == program { return true }
            guard let from = reply.recording.from, let until = reply.recording.until else { return false }
            return from <= time && time < until
        }
        return match.map { status(of: $0.recording, at: $0.url ?? url) }
    }

    public func stopRecording(_ recordingID: String, key: UUID) async throws {
        guard let url = serverURL(recordingID) else { throw RecordingFailure.failed(nil) }
        try await client.cancelRecording(at: url, key: key)
        forgetChannels()
    }

    public func extendRecording(_ recordingID: String, until end: Date, key: UUID) async throws -> RecordingStatus {
        guard let url = serverURL(recordingID) else { throw RecordingFailure.failed(nil) }
        let reply = try await client.moveRecordingEnd(at: url, until: end, key: key)
        return status(of: reply.recording, at: url)
    }

    public func recording(_ recordingID: String) async throws -> RecordingStatus {
        guard let url = serverURL(recordingID) else { throw RecordingFailure.failed(nil) }
        return status(of: try await client.recording(at: url), at: url)
    }

    /// The live channel `itemID` and the airing on it now; nil for anything else, or without guide data.
    private func airingOnNow(_ itemID: MediaItemID) async throws -> (BullpenChannel, BullpenAiring)? {
        guard itemID.source == id else { throw MediaSourceError.wrongSource(itemID) }
        guard itemID.key.hasPrefix(Self.channelPrefix),
              let channel = try await channels().first(where: { channelKey($0) == itemID.key }),
              let airing = channel.airing(at: now()) else { return nil }
        return (channel, airing)
    }

    /// A link (or a recording id) resolved against the server, and only when it stays on the server's origin.
    func serverURL(_ href: String) -> URL? {
        guard let url = try? client.resolve(href), Self.isSameOrigin(url, client.baseURL) else { return nil }
        return url
    }

    private func status(of recording: BullpenRecording, at url: URL) -> RecordingStatus {
        recordingStatus(of: recording, at: url)
    }

    func recordingStatus(of recording: BullpenRecording, at url: URL) -> RecordingStatus {
        RecordingStatus(id: url.absoluteString, state: recording.state, title: recording.fullTitle,
                        start: recording.from, end: recording.until)
    }
}
