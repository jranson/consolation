import Foundation

/// What a server said about a file's version, sent back so it can answer "not modified".
public nonisolated struct RemoteFileValidators: Hashable, Sendable, Codable {
    public var etag: String?
    public var lastModified: String?

    public init(etag: String? = nil, lastModified: String? = nil) {
        self.etag = etag
        self.lastModified = lastModified
    }

    var isEmpty: Bool { etag == nil && lastModified == nil }
}

/// How a download ended.
public nonisolated enum RemoteFileDownload: Hashable, Sendable {
    /// The server said the copy already kept is current; nothing was written.
    case notModified
    /// The file was written, with what identifies its version.
    case downloaded(RemoteFileValidators)
}

/// Downloads a big file (a guide document) to disk. Injected so tests run without the network.
public nonisolated protocol RemoteFileDownloading: Sendable {
    /// GETs `url` into `destination` (replacing it only once the whole file arrived), at most `maxBytes`. With
    /// `validators`, the request is conditional. A response outside 200–299 (other than 304) throws
    /// `RemoteDocumentError.status`; a file over the cap throws `.tooLarge`.
    func download(_ url: URL, to destination: URL, validators: RemoteFileValidators?,
                  maxBytes: Int) async throws -> RemoteFileDownload
}

/// `RemoteFileDownloading` over one ephemeral `URLSession`: no cookies, no cache, nothing sent but the request. The
/// body is streamed to a file beside the destination, so memory use stays small whatever the file's size. Redirects
/// may move to another host (guide files often live on a CDN) but never from https to http.
public nonisolated final class RemoteFileDownloader: NSObject, RemoteFileDownloading, URLSessionTaskDelegate,
    Sendable {
    private static let flushSize = 1 << 20

    private let session: URLSession

    public init(userAgent: String? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 600
        configuration.waitsForConnectivity = false
        if let userAgent { configuration.httpAdditionalHeaders = ["User-Agent": userAgent] }
        session = URLSession(configuration: configuration)
        super.init()
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func download(_ url: URL, to destination: URL, validators: RemoteFileValidators?,
                         maxBytes: Int) async throws -> RemoteFileDownload {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if let etag = validators?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let date = validators?.lastModified { request.setValue(date, forHTTPHeaderField: "If-Modified-Since") }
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
        if status == 304, validators?.isEmpty == false { return .notModified }
        guard (200..<300).contains(status) else { throw RemoteDocumentError.status(status, nil) }
        if response.expectedContentLength > Int64(maxBytes) { throw RemoteDocumentError.tooLarge }
        let partial = destination.appendingPathExtension("partial")
        try await Self.write(bytes, to: partial, maxBytes: maxBytes)
        do {
            if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: partial)
            } else {
                try FileManager.default.moveItem(at: partial, to: destination)
            }
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw RemoteDocumentError.unreachable(error.localizedDescription)
        }
        return .downloaded(RemoteFileValidators(etag: http?.value(forHTTPHeaderField: "ETag"),
                                                lastModified: http?.value(forHTTPHeaderField: "Last-Modified")))
    }

    /// Streams the body into `file`, removing it when the body breaks off or grows past the cap.
    private static func write(_ bytes: URLSession.AsyncBytes, to file: URL, maxBytes: Int) async throws {
        let manager = FileManager.default
        try? manager.removeItem(at: file)
        guard manager.createFile(atPath: file.path(percentEncoded: false), contents: nil),
              let handle = try? FileHandle(forWritingTo: file) else {
            throw RemoteDocumentError.unreachable(String(localized: "The file couldn't be saved."))
        }
        var buffer = Data()
        buffer.reserveCapacity(flushSize)
        var written = 0
        do {
            defer { try? handle.close() }
            for try await byte in bytes {
                buffer.append(byte)
                guard buffer.count >= flushSize else { continue }
                written += buffer.count
                guard written <= maxBytes else { throw RemoteDocumentError.tooLarge }
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
            }
            written += buffer.count
            guard written <= maxBytes else { throw RemoteDocumentError.tooLarge }
            try handle.write(contentsOf: buffer)
        } catch {
            try? manager.removeItem(at: file)
            if let failure = error as? RemoteDocumentError { throw failure }
            throw RemoteDocumentError.unreachable(error.localizedDescription)
        }
    }

    /// Redirects may change host, never drop from https to http.
    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest)
        async -> URLRequest? {
        let wasSecure = task.originalRequest?.url?.scheme?.lowercased() == "https"
        let isSecure = request.url?.scheme?.lowercased() == "https"
        return !wasSecure || isSecure ? request : nil
    }
}
