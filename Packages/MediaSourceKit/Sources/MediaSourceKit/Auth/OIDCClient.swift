import CryptoKit
import Foundation

/// The requests of an OAuth 2.0 public client (no secret) at one OpenID Connect provider: Authorization Code with
/// PKCE for devices with a browser, the Device Authorization Grant for those without, and refresh. Tokens travel
/// only in request bodies and replies, never in a URL.
public nonisolated struct OIDCClient: Sendable {
    public let configuration: OIDCConfiguration
    public let clientID: String
    public let scopes: [String]
    let fetcher: any RemoteDocumentFetching
    let now: @Sendable () -> Date

    public init(configuration: OIDCConfiguration, clientID: String, scopes: [String],
                fetcher: any RemoteDocumentFetching = RemoteDocumentFetcher(),
                now: @escaping @Sendable () -> Date = { .now }) {
        self.configuration = configuration
        self.clientID = clientID
        self.scopes = scopes
        self.fetcher = fetcher
        self.now = now
    }

    /// Reads `issuer`'s configuration.
    @concurrent
    public static func discover(issuer: URL, clientID: String, scopes: [String],
                                fetcher: any RemoteDocumentFetching = RemoteDocumentFetcher()) async throws
        -> OIDCClient {
        guard let url = OIDCConfiguration.discoveryURL(for: issuer) else { throw OIDCError.malformed }
        let data: Data
        do {
            data = try await fetcher.document(at: url, accept: "application/json")
        } catch RemoteDocumentError.unreachable(let message) {
            throw OIDCError.unreachable(message)
        } catch {
            throw OIDCError.malformed
        }
        guard let configuration = try? OIDCConfiguration(data: data, issuer: issuer) else {
            throw OIDCError.malformed
        }
        return OIDCClient(configuration: configuration, clientID: clientID, scopes: scopes, fetcher: fetcher)
    }

    // MARK: - Authorization Code with PKCE

    /// The page to open in the user's browser, with a fresh `state` and PKCE verifier.
    public func authorizationRequest(redirectURI: String) throws(OIDCError) -> OIDCAuthorizationRequest {
        guard let endpoint = configuration.authorizationEndpoint,
              var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: true) else {
            throw .unsupported
        }
        let state = Self.randomToken()
        let verifier = Self.randomToken()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        components.queryItems = (components.queryItems ?? []) + [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let url = components.url else { throw .malformed }
        return OIDCAuthorizationRequest(url: url, redirectURI: redirectURI, state: state, verifier: verifier)
    }

    /// Exchanges the code in the browser's redirect for tokens.
    @concurrent
    public func tokens(from callback: URL, for request: OIDCAuthorizationRequest) async throws -> OIDCTokens {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: true)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == request.state else { throw OIDCError.stateMismatch }
        if let error = value("error") {
            throw error == "access_denied" ? OIDCError.denied : OIDCError.refused(error, value("error_description"))
        }
        guard let code = value("code"), !code.isEmpty else { throw OIDCError.malformed }
        return try await token([
            "grant_type": "authorization_code", "code": code, "redirect_uri": request.redirectURI,
            "client_id": clientID, "code_verifier": request.verifier
        ])
    }

    // MARK: - Device Authorization Grant

    @concurrent
    public func startDeviceAuthorization() async throws -> OIDCDeviceAuthorization {
        guard let endpoint = configuration.deviceAuthorizationEndpoint else { throw OIDCError.unsupported }
        let reply = try await post(endpoint, ["client_id": clientID, "scope": scopes.joined(separator: " ")])
        guard let deviceCode = reply["device_code"] as? String, let userCode = reply["user_code"] as? String,
              let verification = ((reply["verification_uri"] ?? reply["verification_url"]) as? String)
                .flatMap(URL.init(string:)) else { throw OIDCError.malformed }
        let lifetime = (reply["expires_in"] as? Double) ?? 600
        let interval = max((reply["interval"] as? Double) ?? 5, 1)
        return OIDCDeviceAuthorization(
            deviceCode: deviceCode, userCode: userCode, verificationURI: verification,
            verificationURIComplete: (reply["verification_uri_complete"] as? String).flatMap(URL.init(string:)),
            expiresAt: now().addingTimeInterval(lifetime), interval: .seconds(interval))
    }

    /// Asks every `interval` until the user approves on their other device, says no, or the code runs out.
    /// Cancelling the task stops asking.
    @concurrent
    public func tokens(for device: OIDCDeviceAuthorization,
                       sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) })
        async throws -> OIDCTokens {
        var interval = device.interval
        while now() < device.expiresAt {
            try await sleep(interval)
            do {
                return try await token([
                    "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                    "device_code": device.deviceCode, "client_id": clientID
                ])
            } catch OIDCError.refused("authorization_pending", _) {
                continue
            } catch OIDCError.refused("slow_down", _) {
                interval += .seconds(5)
            } catch OIDCError.refused("expired_token", _) {
                throw OIDCError.expired
            } catch OIDCError.refused("access_denied", _) {
                throw OIDCError.denied
            }
        }
        throw OIDCError.expired
    }

    // MARK: - Refresh

    /// New tokens for a refresh token. A provider that rotates refresh tokens sends the next one.
    @concurrent
    public func refresh(_ refreshToken: String) async throws -> OIDCTokens {
        var tokens = try await token([
            "grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID
        ])
        if tokens.refreshToken == nil { tokens.refreshToken = refreshToken }
        return tokens
    }

    // MARK: - Requests

    private func token(_ form: [String: String]) async throws -> OIDCTokens {
        let reply = try await post(configuration.tokenEndpoint, form)
        guard let access = reply["access_token"] as? String, !access.isEmpty else { throw OIDCError.malformed }
        if let type = reply["token_type"] as? String, type.lowercased() != "bearer" { throw OIDCError.malformed }
        let expires = (reply["expires_in"] as? Double).map { now().addingTimeInterval($0) }
        return OIDCTokens(accessToken: access, refreshToken: reply["refresh_token"] as? String, expiresAt: expires)
    }

    /// A form POST; a refusal throws `OIDCError.refused` with the provider's error code.
    private func post(_ url: URL, _ form: [String: String]) async throws -> [String: Any] {
        let body = form.sorted { $0.key < $1.key }
            .map { "\(Self.formEncoded($0.key))=\(Self.formEncoded($0.value))" }.joined(separator: "&")
        let request = RemoteRequest(method: "POST", url: url, accept: "application/json", body: Data(body.utf8),
                                    headers: ["Content-Type": "application/x-www-form-urlencoded"])
        let response: RemoteResponse
        do {
            response = try await fetcher.send(request)
        } catch RemoteDocumentError.unreachable(let message) {
            throw OIDCError.unreachable(message)
        } catch {
            throw OIDCError.malformed
        }
        let reply = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
        guard response.isSuccess else {
            throw OIDCError.refused((reply?["error"] as? String) ?? "http_\(response.status)",
                                    reply?["error_description"] as? String)
        }
        guard let reply else { throw OIDCError.malformed }
        return reply
    }

    static func formEncoded(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// 32 random bytes, base64url: a `state`, or a PKCE verifier (43 characters, RFC 7636 §4.1).
    static func randomToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
