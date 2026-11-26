import Foundation

/// `ServerSentEventConnecting` over one ephemeral `URLSession`: no cookies, no cache. A connection that hears nothing
/// for `idleTimeout` (servers send keep-alive comments) fails, so a dead one is noticed. Redirects to another origin
/// are refused, so a header meant for one server never reaches another. Creating one connects nowhere.
public nonisolated final class ServerSentEventStream: NSObject, ServerSentEventConnecting, URLSessionTaskDelegate,
    Sendable {
    public static let mediaType = "text/event-stream"

    private let headers: @Sendable () async -> [String: String]
    private let userAgent: String?
    private let session: URLSession
    private let maxEventBytes: Int

    /// - Parameters:
    ///   - headers: read for every connection (a credential that may have been renewed).
    ///   - idleTimeout: how long a connection may stay silent.
    public init(userAgent: String? = nil, idleTimeout: Duration = .seconds(45),
                maxEventBytes: Int = ServerSentEventParser.defaultMaxEventBytes,
                headers: @escaping @Sendable () async -> [String: String] = { [:] }) {
        self.headers = headers
        self.userAgent = userAgent
        self.maxEventBytes = maxEventBytes
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = TimeInterval(idleTimeout.components.seconds)
        configuration.timeoutIntervalForResource = 60 * 60 * 24 * 365
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
        super.init()
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func updates(at url: URL, lastEventID: String?) -> AsyncThrowingStream<ServerSentEventUpdate, any Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: ServerSentEventUpdate.self,
                                                                    bufferingPolicy: .bufferingOldest(256))
        let task = Task { [self] in
            do {
                try await read(url, lastEventID: lastEventID, into: continuation)
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    @concurrent
    private func read(_ url: URL, lastEventID: String?,
                      into continuation: AsyncThrowingStream<ServerSentEventUpdate, any Error>.Continuation)
        async throws {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(Self.mediaType, forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        for (name, value) in await headers() { request.setValue(value, forHTTPHeaderField: name) }
        if let userAgent { request.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
        if let lastEventID, !lastEventID.isEmpty {
            request.setValue(lastEventID, forHTTPHeaderField: "Last-Event-ID")
        }
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: self)
        } catch {
            throw RemoteDocumentError.unreachable(error.localizedDescription)
        }
        defer { bytes.task.cancel() }
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 200
        guard status == 200 else { throw RemoteDocumentError.status(status, await Self.problem(in: bytes)) }
        let type = http?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? Self.mediaType
        guard type.hasPrefix(Self.mediaType) else { throw RemoteDocumentError.malformed("not an event stream") }
        continuation.yield(.open)
        var parser = ServerSentEventParser(maxEventBytes: maxEventBytes)
        var retry: Duration?
        do {
            for try await byte in bytes {
                let event = parser.consume(byte)
                if parser.retry != retry, let asked = parser.retry {
                    retry = asked
                    continuation.yield(.retry(asked))
                }
                if let event { continuation.yield(.event(event)) }
            }
        } catch {
            throw RemoteDocumentError.unreachable(error.localizedDescription)
        }
    }

    /// A refusal's Problem Details, from at most its first 64 KB.
    private static func problem(in bytes: URLSession.AsyncBytes) async -> ProblemDetails? {
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < 1 << 16 else { break }
                data.append(byte)
            }
        } catch {
            return nil
        }
        return try? JSONDecoder().decode(ProblemDetails.self, from: data)
    }

    /// Redirects stay on the origin asked for.
    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest)
        async -> URLRequest? {
        guard let original = task.originalRequest?.url, let target = request.url else { return nil }
        let sameOrigin = original.scheme?.lowercased() == target.scheme?.lowercased()
            && original.host()?.lowercased() == target.host()?.lowercased() && original.port == target.port
        return sameOrigin ? request : nil
    }
}
