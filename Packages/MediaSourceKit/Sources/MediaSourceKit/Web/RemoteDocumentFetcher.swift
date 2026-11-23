import Foundation

/// Fetches a server's small JSON documents (catalogs, feeds, channel lists). Injected so tests run without the
/// network.
public nonisolated protocol RemoteDocumentFetching: Sendable {
    /// The body of a GET of `url`, at most `RemoteDocumentFetcher.maxBytes`. A response outside 200–299 throws
    /// `RemoteDocumentError.status`, with the server's Problem Details when it sent them.
    func document(at url: URL, accept: String) async throws -> Data
    /// Sends a request that changes something on the server (POST, PATCH, DELETE), only on a user action. Every
    /// status comes back as a response, so the caller reads a refusal's body; only a request that got no answer
    /// throws.
    func send(_ request: RemoteRequest) async throws -> RemoteResponse
}

public extension RemoteDocumentFetching {
    /// A read-only fetcher sends nothing.
    func send(_ request: RemoteRequest) async throws -> RemoteResponse {
        throw RemoteDocumentError.unreachable("This source can't send changes.")
    }
}

/// A request with a body, for `RemoteDocumentFetching.send(_:)`.
public nonisolated struct RemoteRequest: Hashable, Sendable {
    public var method: String
    public var url: URL
    public var accept: String
    public var body: Data?
    /// For example `Content-Type`, `Idempotency-Key` and `If-Match`.
    public var headers: [String: String]

    public init(method: String, url: URL, accept: String = "application/json", body: Data? = nil,
                headers: [String: String] = [:]) {
        self.method = method
        self.url = url
        self.accept = accept
        self.body = body
        self.headers = headers
    }
}

/// A server's answer to a `RemoteRequest`, whatever its status.
public nonisolated struct RemoteResponse: Hashable, Sendable {
    public var status: Int
    public var body: Data
    /// Header names in lower case.
    public var headers: [String: String]

    public init(status: Int, body: Data = Data(), headers: [String: String] = [:]) {
        self.status = status
        self.body = body
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }) { first, _ in first }
    }

    public var isSuccess: Bool { (200..<300).contains(status) }

    /// The body as Problem Details, when it is one.
    public var problem: ProblemDetails? {
        try? JSONDecoder().decode(ProblemDetails.self, from: body)
    }
}

/// Why a document couldn't be read.
public nonisolated enum RemoteDocumentError: Error, Hashable, Sendable {
    case status(Int, ProblemDetails?)
    /// Bigger than the cap: a catalog never is.
    case tooLarge
    /// The request never got an answer (the message is the system's).
    case unreachable(String)
    /// The body isn't what the source expected.
    case malformed(String)
}

/// `RemoteDocumentFetching` over one ephemeral `URLSession`: no cookies, no cache, a 15 s timeout and an 8 MB cap.
/// A source that needs a credential passes it in `headers`. Redirects to another origin are refused, so a header
/// meant for one server never reaches another.
public nonisolated final class RemoteDocumentFetcher: NSObject, RemoteDocumentFetching, URLSessionTaskDelegate,
    Sendable {
    public static let maxBytes = 8 << 20

    private let headers: [String: String]
    private let session: URLSession

    public init(headers: [String: String] = [:], userAgent: String? = nil) {
        var all = headers
        if let userAgent { all["User-Agent"] = userAgent }
        self.headers = all
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 15
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
        super.init()
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func document(at url: URL, accept: String) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: self)
        } catch {
            throw RemoteDocumentError.unreachable(error.localizedDescription)
        }
        defer { bytes.task.cancel() }
        if response.expectedContentLength > Int64(Self.maxBytes) { throw RemoteDocumentError.tooLarge }
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < Self.maxBytes else { throw RemoteDocumentError.tooLarge }
                data.append(byte)
            }
        } catch let error as RemoteDocumentError {
            throw error
        } catch {
            throw RemoteDocumentError.unreachable(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else {
            throw RemoteDocumentError.status(status, try? JSONDecoder().decode(ProblemDetails.self, from: data))
        }
        return data
    }

    public func send(_ remote: RemoteRequest) async throws -> RemoteResponse {
        var request = URLRequest(url: remote.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = remote.method
        request.httpBody = remote.body
        request.setValue(remote.accept, forHTTPHeaderField: "Accept")
        for (name, value) in headers.merging(remote.headers, uniquingKeysWith: { _, sent in sent }) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: self)
        } catch {
            throw RemoteDocumentError.unreachable(error.localizedDescription)
        }
        guard data.count <= Self.maxBytes else { throw RemoteDocumentError.tooLarge }
        let http = response as? HTTPURLResponse
        let fields = (http?.allHeaderFields ?? [:]).reduce(into: [String: String]()) { fields, field in
            if let name = field.key as? String, let value = field.value as? String { fields[name] = value }
        }
        return RemoteResponse(status: http?.statusCode ?? 200, body: data, headers: fields)
    }

    /// Redirects stay on the origin asked for, so a header meant for one server never reaches another.
    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest)
        async -> URLRequest? {
        guard let original = task.originalRequest?.url, let target = request.url else { return nil }
        let sameOrigin = original.scheme?.lowercased() == target.scheme?.lowercased()
            && original.host()?.lowercased() == target.host()?.lowercased() && original.port == target.port
        return sameOrigin ? request : nil
    }
}
