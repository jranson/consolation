import Foundation
import Synchronization
import Testing
@testable import MediaSourceKit

/// OpenID Connect sign-in against a scripted provider: discovery, Authorization Code with PKCE, the Device
/// Authorization Grant, renewal, and which requests carry the token.
@Suite("OpenID Connect sign-in", .timeLimit(.minutes(1)))
struct OIDCTests {
    static let issuer = URL(string: "https://id.home.example/")!
    static let server = URL(string: "https://bullpen.home.example/")!
    static let scopes = ["openid", "offline_access", "record"]
    static let source = SourceID(raw: "bullpen:den")

    static let discovery = Data("""
    {"issuer": "https://id.home.example", "authorization_endpoint": "https://id.home.example/authorize",
     "token_endpoint": "https://id.home.example/token",
     "device_authorization_endpoint": "https://id.home.example/device"}
    """.utf8)

    static func tokens(_ access: String, refresh: String? = "refresh-1", expiresIn: Int = 3600) -> RemoteResponse {
        let refreshMember = refresh.map { #","refresh_token":"\#($0)""# } ?? ""
        return RemoteResponse(status: 200, body: Data("""
        {"access_token":"\(access)","token_type":"Bearer","expires_in":\(expiresIn)\(refreshMember)}
        """.utf8))
    }

    static func refusal(_ code: String) -> RemoteResponse {
        RemoteResponse(status: 400, body: Data(#"{"error":"\#(code)"}"#.utf8))
    }

    static func client(_ provider: ScriptedProvider) async throws -> OIDCClient {
        try await OIDCClient.discover(issuer: issuer, clientID: "player", scopes: scopes, fetcher: provider)
    }

    static func form(_ request: RemoteRequest?) -> [String: String] {
        let body = String(bytes: request?.body ?? Data(), encoding: .utf8) ?? ""
        var form: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? "" }
            if parts.count == 2 { form[parts[0]] = parts[1] }
        }
        return form
    }

    @Test func discoveryReadsTheIssuersEndpointsAndRefusesAnotherIssuers() async throws {
        let client = try await Self.client(ScriptedProvider())
        #expect(client.configuration.tokenEndpoint.absoluteString == "https://id.home.example/token")
        #expect(client.configuration.deviceAuthorizationEndpoint?.path() == "/device")
        #expect(OIDCConfiguration.discoveryURL(for: URL(string: "https://id.home.example/realms/home/")!)?
            .absoluteString == "https://id.home.example/realms/home/.well-known/openid-configuration")
        #expect(throws: RemoteDocumentError.self) {
            try OIDCConfiguration(data: Self.discovery, issuer: URL(string: "https://other.example/")!)
        }
    }

    @Test func theBrowserSignInSendsAChallengeAndExchangesTheCodeWithItsVerifier() async throws {
        let provider = ScriptedProvider(replies: ["/token": [Self.tokens("access-1")]])
        let client = try await Self.client(provider)
        let request = try client.authorizationRequest(redirectURI: "player:/oauth")
        let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        #expect(request.url.path() == "/authorize")
        #expect(value("response_type") == "code")
        #expect(value("client_id") == "player")
        #expect(value("scope") == "openid offline_access record")
        #expect(value("code_challenge_method") == "S256")
        #expect(value("code_challenge")?.count == 43)
        #expect(value("code_challenge") != request.verifier)
        #expect(!request.url.absoluteString.contains(request.verifier))

        let callback = URL(string: "player:/oauth?code=abc&state=\(request.state)")!
        let tokens = try await client.tokens(from: callback, for: request)
        #expect(tokens.accessToken == "access-1")
        #expect(tokens.refreshToken == "refresh-1")
        let form = Self.form(provider.sent.last)
        #expect(form["grant_type"] == "authorization_code")
        #expect(form["code"] == "abc")
        #expect(form["code_verifier"] == request.verifier)
        #expect(form["redirect_uri"] == "player:/oauth")
    }

    @Test func aRedirectWithAnotherStateOrADenialIsRefused() async throws {
        let provider = ScriptedProvider()
        let client = try await Self.client(provider)
        let request = try client.authorizationRequest(redirectURI: "player:/oauth")
        await #expect(throws: OIDCError.stateMismatch) {
            try await client.tokens(from: URL(string: "player:/oauth?code=abc&state=forged")!, for: request)
        }
        await #expect(throws: OIDCError.denied) {
            try await client.tokens(from: URL(string: "player:/oauth?error=access_denied&state=\(request.state)")!,
                                    for: request)
        }
        #expect(provider.sent.isEmpty)
    }

    @Test func theDeviceGrantShowsACodeAndAsksUntilItIsApproved() async throws {
        let device = RemoteResponse(status: 200, body: Data("""
        {"device_code":"device-1","user_code":"WDJB-MJHT","verification_uri":"https://id.home.example/activate",
         "verification_uri_complete":"https://id.home.example/activate?user_code=WDJB-MJHT",
         "expires_in":600,"interval":5}
        """.utf8))
        let provider = ScriptedProvider(replies: [
            "/device": [device],
            "/token": [Self.refusal("authorization_pending"), Self.refusal("slow_down"), Self.tokens("access-2")]
        ])
        let client = try await Self.client(provider)
        let started = try await client.startDeviceAuthorization()
        #expect(started.userCode == "WDJB-MJHT")
        #expect(started.verificationURI.absoluteString == "https://id.home.example/activate")
        #expect(started.interval == .seconds(5))

        let waits = Mutex<[Duration]>([])
        let tokens = try await client.tokens(for: started) { wait in waits.withLock { $0.append(wait) } }
        #expect(tokens.accessToken == "access-2")
        // Asked to slow down once: 5 s more from then on.
        #expect(waits.withLock { $0 } == [.seconds(5), .seconds(5), .seconds(10)])
        #expect(Self.form(provider.sent.last)["device_code"] == "device-1")
    }

    @Test func aDeniedOrExpiredDeviceCodeStopsAsking() async throws {
        for (code, expected) in [("access_denied", OIDCError.denied), ("expired_token", .expired)] {
            let device = RemoteResponse(status: 200, body: Data("""
            {"device_code":"d","user_code":"AAAA","verification_uri":"https://id.home.example/activate"}
            """.utf8))
            let provider = ScriptedProvider(replies: ["/device": [device], "/token": [Self.refusal(code)]])
            let client = try await Self.client(provider)
            let started = try await client.startDeviceAuthorization()
            await #expect(throws: expected) { try await client.tokens(for: started) { _ in } }
        }
    }

    @Test func aSessionRenewsAnExpiringTokenAndKeepsARotatedRefreshToken() async throws {
        let provider = ScriptedProvider(replies: ["/token": [Self.tokens("access-2", refresh: "refresh-2"),
                                                             Self.tokens("access-3", refresh: nil)]])
        let backing = InMemoryCredentialBacking()
        let store = CredentialStore(service: "test", backing: backing)
        let clock = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
        let saved = OIDCSession.Saved(issuer: Self.issuer, clientID: "player", scopes: Self.scopes,
                                      refreshToken: "refresh-1")
        let session = OIDCSession(saved: saved, store: store, source: Self.source, fetcher: provider) {
            clock.withLock { $0 }
        }
        #expect(await session.accessToken() == "access-2")
        #expect(await session.accessToken() == "access-2")
        #expect(provider.sent.count == 1)
        #expect(Self.form(provider.sent.last)["refresh_token"] == "refresh-1")
        let kept = try #require(try await store.secret(source: Self.source, label: OIDCSession.credentialLabel))
        #expect(OIDCSession.saved(from: kept)?.refreshToken == "refresh-2")

        // Within a minute of its end, the next request renews it with the rotated refresh token.
        clock.withLock { $0 += 3_590 }
        #expect(await session.accessToken() == "access-3")
        #expect(Self.form(provider.sent.last)["refresh_token"] == "refresh-2")
    }

    @Test func aRefusedRefreshTokenMeansSigningInAgain() async throws {
        let provider = ScriptedProvider(replies: ["/token": [Self.refusal("invalid_grant")]])
        let saved = OIDCSession.Saved(issuer: Self.issuer, clientID: "player", scopes: Self.scopes,
                                      refreshToken: "revoked")
        let session = OIDCSession(saved: saved, store: nil, source: Self.source, fetcher: provider)
        #expect(await session.accessToken() == nil)
        #expect(await session.isSignedOut)
        #expect(await session.accessToken() == nil)
        #expect(provider.sent.count == 1)
    }

    @Test func theTokenGoesOnlyToTheServersOriginAndA401RenewsItOnce() async throws {
        let provider = ScriptedProvider(replies: ["/token": [Self.tokens("access-1"), Self.tokens("access-2")]])
        let saved = OIDCSession.Saved(issuer: Self.issuer, clientID: "player", scopes: Self.scopes,
                                      refreshToken: "refresh-1")
        let session = OIDCSession(saved: saved, store: nil, source: Self.source, fetcher: provider)
        let answers = [RemoteResponse(status: 401), RemoteResponse(status: 200, body: Data("{}".utf8))]
        let server = ScriptedProvider(replies: ["/api/v1/channels": answers,
                                                "/art.png": [RemoteResponse(status: 200)]])
        let fetcher = AuthorizedFetcher(base: server, session: session, origin: Self.server)
        let body = try await fetcher.document(at: URL(string: "https://bullpen.home.example/api/v1/channels")!,
                                              accept: "application/json")
        #expect(body == Data("{}".utf8))
        #expect(server.sent.map { $0.headers["Authorization"] } == ["Bearer access-1", "Bearer access-2"])

        _ = try await fetcher.send(RemoteRequest(method: "GET", url: URL(string: "https://img.example/art.png")!))
        #expect(server.sent.last?.headers["Authorization"] == nil)
    }

    @Test func aSignedInSourceReadsAServerThatAsksForSignInAndAnotherIssuersSignInDoesNot() async throws {
        let provider = ScriptedProvider(replies: ["/token": [Self.tokens("access-1")]])
        let documents = try BullpenFixture.server(catalog: try BullpenFixture.data("api-catalog")).documents
        func source(issuer: URL) -> (BullpenSource, FixtureFetcher) {
            let saved = OIDCSession.Saved(issuer: issuer, clientID: "player", scopes: Self.scopes,
                                          refreshToken: "refresh-1")
            let session = OIDCSession(saved: saved, store: nil, source: Self.source, fetcher: provider)
            let fetcher = FixtureFetcher(documents: documents)
            let made = BullpenSource(id: Self.source, name: "Den",
                                     client: BullpenClient(baseURL: BullpenFixture.base, fetcher: fetcher),
                                     authorization: session)
            return (made, fetcher)
        }
        let (signedIn, _) = source(issuer: Self.issuer)
        #expect(try await signedIn.signInIssuer() == Self.issuer)
        let live = MediaItemID(source: Self.source, key: BullpenSource.liveKey)
        #expect(try await !signedIn.children(of: live, page: .all).items.isEmpty)
        #expect(await signedIn.status() == .ready)

        let (elsewhere, fetcher) = source(issuer: URL(string: "https://other.example/")!)
        await #expect(throws: RemoteDocumentError.status(401, nil)) {
            try await elsewhere.children(of: live, page: .all)
        }
        #expect(await elsewhere.status() == .authRequired)
        #expect(!fetcher.requests.contains("/api/v1/channels"))
    }
}

/// An identity provider (or a server) answering from scripts: the discovery document, then each path's replies in
/// order (the last one repeats).
final class ScriptedProvider: RemoteDocumentFetching {
    private let replies: Mutex<[String: [RemoteResponse]]>
    private let sentRequests = Mutex<[RemoteRequest]>([])

    init(replies: [String: [RemoteResponse]] = [:]) {
        self.replies = Mutex(replies)
    }

    var sent: [RemoteRequest] { sentRequests.withLock { $0 } }

    func document(at url: URL, accept: String) async throws -> Data {
        guard url.path() == "/.well-known/openid-configuration" else { throw RemoteDocumentError.status(404, nil) }
        return OIDCTests.discovery
    }

    func send(_ request: RemoteRequest) async throws -> RemoteResponse {
        sentRequests.withLock { $0.append(request) }
        return replies.withLock { replies in
            guard var queue = replies[request.url.path()], let next = queue.first else {
                return RemoteResponse(status: 404)
            }
            if queue.count > 1 { queue.removeFirst() }
            replies[request.url.path()] = queue
            return next
        }
    }
}
