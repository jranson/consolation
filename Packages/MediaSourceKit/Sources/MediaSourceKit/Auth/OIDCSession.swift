import Foundation

/// One source's sign-in at its OpenID Connect provider: hands out a current access token, renewing it with the
/// refresh token shortly before it runs out. What is kept (`Saved`, in the `CredentialStore`: the Keychain) is the
/// refresh token and where it belongs; access tokens stay in memory. Creating one connects nowhere.
public actor OIDCSession {
    /// What a sign-in leaves in the credential store.
    public nonisolated struct Saved: Codable, Hashable, Sendable {
        public var issuer: URL
        public var clientID: String
        public var scopes: [String]
        public var refreshToken: String

        public init(issuer: URL, clientID: String, scopes: [String], refreshToken: String) {
            self.issuer = issuer
            self.clientID = clientID
            self.scopes = scopes
            self.refreshToken = refreshToken
        }
    }

    /// The credential store label a sign-in is kept under.
    public static let credentialLabel = "oidc"
    /// An access token this close to its end is renewed first.
    static let renewalMargin: TimeInterval = 60

    /// The provider this sign-in belongs to.
    public nonisolated let issuer: URL
    private var saved: Saved
    private let store: CredentialStore?
    private let source: SourceID
    private let fetcher: any RemoteDocumentFetching
    private let now: @Sendable () -> Date
    private var client: OIDCClient?
    private var tokens: OIDCTokens?
    private var renewal: Task<OIDCTokens?, Never>?
    /// The provider no longer accepts the refresh token: the user must sign in again.
    public private(set) var isSignedOut = false

    /// - Parameters:
    ///   - tokens: the tokens a sign-in just returned, so the first request needs no renewal.
    ///   - store: where a rotated refresh token is saved; nil keeps it in memory only (tests).
    public init(saved: Saved, tokens: OIDCTokens? = nil, store: CredentialStore?, source: SourceID,
                fetcher: any RemoteDocumentFetching = RemoteDocumentFetcher(),
                now: @escaping @Sendable () -> Date = { .now }) {
        issuer = saved.issuer
        self.saved = saved
        self.tokens = tokens
        self.store = store
        self.source = source
        self.fetcher = fetcher
        self.now = now
    }

    /// Keeps a finished sign-in. Throws when the provider gave no refresh token (it must allow `offline_access`),
    /// or when the store refuses.
    @discardableResult
    public static func save(_ tokens: OIDCTokens, from client: OIDCClient, in store: CredentialStore,
                            source: SourceID) async throws -> Saved {
        guard let refreshToken = tokens.refreshToken else { throw OIDCError.refused("no_refresh_token", nil) }
        let saved = Saved(issuer: client.configuration.issuer, clientID: client.clientID, scopes: client.scopes,
                          refreshToken: refreshToken)
        try await store.set(try JSONEncoder().encode(saved), source: source, label: credentialLabel)
        return saved
    }

    /// A sign-in read back from stored bytes.
    public static func saved(from data: Data) -> Saved? {
        try? JSONDecoder().decode(Saved.self, from: data)
    }

    /// An access token that works now, or nil when the user must sign in again (or the provider can't be reached).
    /// - Parameter rejected: a token the server just refused (401); a different one is fetched.
    public func accessToken(replacing rejected: String? = nil) async -> String? {
        if let tokens, tokens.accessToken != rejected, !isExpiring(tokens) { return tokens.accessToken }
        guard !isSignedOut else { return nil }
        if let renewal { return await renewal.value?.accessToken }
        let task = Task { await renew() }
        renewal = task
        let renewed = await task.value
        renewal = nil
        return renewed?.accessToken
    }

    /// `Authorization: Bearer …`, or nothing without a token.
    public func authorizationHeaders() async -> [String: String] {
        guard let token = await accessToken() else { return [:] }
        return ["Authorization": "Bearer " + token]
    }

    private func isExpiring(_ tokens: OIDCTokens) -> Bool {
        guard let expiresAt = tokens.expiresAt else { return false }
        return expiresAt.timeIntervalSince(now()) < Self.renewalMargin
    }

    private func renew() async -> OIDCTokens? {
        do {
            let client = try await currentClient()
            let renewed = try await client.refresh(saved.refreshToken)
            tokens = renewed
            if let rotated = renewed.refreshToken, rotated != saved.refreshToken {
                saved.refreshToken = rotated
                if let data = try? JSONEncoder().encode(saved) {
                    try? await store?.set(data, source: source, label: Self.credentialLabel)
                }
            }
            return renewed
        } catch OIDCError.refused(let code, _) where code == "invalid_grant" || code == "invalid_client" {
            isSignedOut = true
            tokens = nil
            return nil
        } catch {
            // Unreachable for now: the next request tries again.
            return nil
        }
    }

    private func currentClient() async throws -> OIDCClient {
        if let client { return client }
        let found = try await OIDCClient.discover(issuer: saved.issuer, clientID: saved.clientID,
                                                  scopes: saved.scopes, fetcher: fetcher)
        let made = OIDCClient(configuration: found.configuration, clientID: saved.clientID, scopes: saved.scopes,
                              fetcher: fetcher, now: now)
        client = made
        return made
    }
}

/// Adds a session's bearer token to requests for one origin, and only that origin: the server the sign-in is for.
/// A 401 renews the token once and asks again.
public nonisolated struct AuthorizedFetcher: RemoteDocumentFetching {
    let base: any RemoteDocumentFetching
    let session: OIDCSession
    let origin: URL

    public init(base: any RemoteDocumentFetching, session: OIDCSession, origin: URL) {
        self.base = base
        self.session = session
        self.origin = origin
    }

    public func document(at url: URL, accept: String) async throws -> Data {
        guard url.hasSameOrigin(as: origin) else { return try await base.document(at: url, accept: accept) }
        let response = try await send(RemoteRequest(method: "GET", url: url, accept: accept))
        guard response.isSuccess else { throw RemoteDocumentError.status(response.status, response.problem) }
        return response.body
    }

    public func send(_ request: RemoteRequest) async throws -> RemoteResponse {
        guard request.url.hasSameOrigin(as: origin), let token = await session.accessToken() else {
            return try await base.send(request)
        }
        let response = try await base.send(request.authorized(with: token))
        guard response.status == 401, let fresh = await session.accessToken(replacing: token), fresh != token
        else { return response }
        return try await base.send(request.authorized(with: fresh))
    }
}

nonisolated extension RemoteRequest {
    func authorized(with token: String) -> RemoteRequest {
        var request = self
        request.headers["Authorization"] = "Bearer " + token
        return request
    }
}

nonisolated extension URL {
    /// The same scheme, host and port.
    func hasSameOrigin(as other: URL) -> Bool {
        scheme?.lowercased() == other.scheme?.lowercased() && host()?.lowercased() == other.host()?.lowercased()
            && (port ?? defaultPort) == (other.port ?? other.defaultPort)
    }

    private var defaultPort: Int? {
        switch scheme?.lowercased() {
        case "https": 443
        case "http": 80
        default: nil
        }
    }
}
