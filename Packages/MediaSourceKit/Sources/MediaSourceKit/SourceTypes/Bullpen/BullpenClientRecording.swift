import Foundation

/// Bullpen's recording calls: the only requests that change anything on the server, sent only when the user asks.
/// Each carries an `Idempotency-Key` that is one per press and reused on a retry, so a lost reply records once.
/// A refusal throws `RecordingFailure`.
extension BullpenClient {
    /// A recording and the URL it lives at (its `Location`, else its `self` link).
    nonisolated struct RecordingReply: Sendable {
        var recording: BullpenRecording
        var url: URL?
    }

    /// `POST` to an airing's `rel/record` link.
    @concurrent
    func createRecording(at url: URL, _ request: BullpenRecordingRequest, key: UUID) async throws -> RecordingReply {
        let response = try await send("POST", to: url, body: JSONEncoder().encode(request), key: key)
        return try reply(response, at: url)
    }

    /// `POST` to an airing's `rel/record-series` link: the rule's scheduled recordings.
    @concurrent
    func createRule(at url: URL, _ request: BullpenRecordingRuleRequest, key: UUID) async throws -> [RecordingReply] {
        let response = try await send("POST", to: url, body: JSONEncoder().encode(request), key: key)
        let rule = try decoded(BullpenRecordingRule.self, from: response)
        return rule.scheduled.map { RecordingReply(recording: $0, url: $0.selfHref.flatMap { link(url, $0) }) }
    }

    /// `DELETE` a recording: stops one under way (what was recorded stays) or cancels a scheduled one.
    @concurrent
    func cancelRecording(at url: URL, key: UUID) async throws {
        _ = try await send("DELETE", to: url, body: nil, key: key)
    }

    /// `PATCH` a recording's end.
    @concurrent
    func moveRecordingEnd(at url: URL, until end: Date, key: UUID) async throws -> RecordingReply {
        let patch = BullpenRecordingPatch(until: end.formatted(.iso8601))
        let response = try await send("PATCH", to: url, body: JSONEncoder().encode(patch), key: key,
                                      contentType: "application/merge-patch+json")
        return try reply(response, at: url)
    }

    private func send(_ method: String, to url: URL, body: Data?, key: UUID,
                      contentType: String = "application/json") async throws -> RemoteResponse {
        var headers = ["Idempotency-Key": key.uuidString.lowercased()]
        if body != nil { headers["Content-Type"] = contentType }
        let request = RemoteRequest(method: method, url: url, accept: "application/json, application/problem+json",
                                    body: body, headers: headers)
        let response: RemoteResponse
        do {
            response = try await fetcher.send(request)
        } catch let error as RemoteDocumentError {
            if case .unreachable(let message) = error { throw RecordingFailure.failed(message) }
            throw RecordingFailure.failed(nil)
        }
        guard response.isSuccess else { throw RecordingFailure(bullpen: response) }
        return response
    }

    private func reply(_ response: RemoteResponse, at url: URL) throws -> RecordingReply {
        let recording = try decoded(BullpenRecording.self, from: response)
        let location = response.headers["location"] ?? recording.selfHref
        return RecordingReply(recording: recording, url: location.flatMap { link(url, $0) } ?? url)
    }

    private func decoded<T: Decodable>(_ type: T.Type, from response: RemoteResponse) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: response.body)
        } catch {
            throw RecordingFailure.failed("The server sent something unexpected.")
        }
    }

    /// A link from a reply, resolved against the request's URL.
    private func link(_ base: URL, _ href: String) -> URL? {
        URL(string: href, relativeTo: base)?.absoluteURL
    }
}
