import Foundation

/// An OpenID Connect provider's own description of itself (OpenID Connect Discovery 1.0, RFC 8414): where a client
/// asks for sign-in and for tokens. Read from `<issuer>/.well-known/openid-configuration`.
public nonisolated struct OIDCConfiguration: Hashable, Sendable {
    public var issuer: URL
    /// Authorization Code with PKCE starts here (in the user's browser).
    public var authorizationEndpoint: URL?
    public var tokenEndpoint: URL
    /// The Device Authorization Grant (RFC 8628) starts here; nil when the provider doesn't offer it.
    public var deviceAuthorizationEndpoint: URL?

    public init(issuer: URL, authorizationEndpoint: URL? = nil, tokenEndpoint: URL,
                deviceAuthorizationEndpoint: URL? = nil) {
        self.issuer = issuer
        self.authorizationEndpoint = authorizationEndpoint
        self.tokenEndpoint = tokenEndpoint
        self.deviceAuthorizationEndpoint = deviceAuthorizationEndpoint
    }

    /// Where an issuer publishes its configuration: its path with `/.well-known/openid-configuration` added.
    public static func discoveryURL(for issuer: URL) -> URL? {
        guard var components = URLComponents(url: issuer, resolvingAgainstBaseURL: true),
              ["http", "https"].contains(components.scheme?.lowercased() ?? "") else { return nil }
        components.query = nil
        components.fragment = nil
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        components.path = path + "/.well-known/openid-configuration"
        return components.url
    }

    /// Parses a configuration read for `issuer`. The document must name that same issuer (so one provider can't
    /// stand in for another) and a token endpoint; endpoints that aren't http(s) are refused.
    public init(data: Data, issuer: URL) throws(RemoteDocumentError) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let named = (root["issuer"] as? String).flatMap(URL.init(string:)),
              Self.normalized(named) == Self.normalized(issuer),
              let token = Self.endpoint(root["token_endpoint"]) else {
            throw .malformed("not this issuer's OpenID configuration")
        }
        self.issuer = issuer
        tokenEndpoint = token
        authorizationEndpoint = Self.endpoint(root["authorization_endpoint"])
        deviceAuthorizationEndpoint = Self.endpoint(root["device_authorization_endpoint"])
    }

    /// An issuer as compared: lower-case scheme and host, no trailing slash.
    public static func normalized(_ issuer: URL) -> String {
        var text = issuer.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        guard let scheme = issuer.scheme, let host = issuer.host() else { return text }
        let prefix = "\(scheme)://\(host)"
        guard text.lowercased().hasPrefix(prefix.lowercased()) else { return text }
        return prefix.lowercased() + text.dropFirst(prefix.count)
    }

    private static func endpoint(_ value: Any?) -> URL? {
        guard let text = value as? String, let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host() != nil else { return nil }
        return url
    }
}

/// What a token endpoint hands out.
public nonisolated struct OIDCTokens: Hashable, Sendable {
    public var accessToken: String
    /// To get the next access token without asking the user; nil when the provider gave none.
    public var refreshToken: String?
    /// When the access token stops working; nil when the provider didn't say.
    public var expiresAt: Date?

    public init(accessToken: String, refreshToken: String? = nil, expiresAt: Date? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }
}

/// Why a sign-in or a token request didn't work.
public nonisolated enum OIDCError: Error, Hashable, Sendable {
    /// The provider doesn't offer this way of signing in.
    case unsupported
    /// The user said no.
    case denied
    /// The code ran out before the user approved it.
    case expired
    /// The answer isn't to the request that was made (its `state` differs).
    case stateMismatch
    /// The provider refused, with its error code (`invalid_grant`) and description.
    case refused(String, String?)
    /// The provider didn't answer (the message is the system's).
    case unreachable(String)
    case malformed
}

/// A sign-in under way in the user's browser (Authorization Code with PKCE, RFC 7636).
public nonisolated struct OIDCAuthorizationRequest: Hashable, Sendable {
    /// What the browser opens.
    public var url: URL
    public var redirectURI: String
    /// Sent back by the provider unchanged.
    public var state: String
    /// The PKCE secret, sent only with the token request.
    public var verifier: String
}

/// A sign-in under way on another device (the Device Authorization Grant, RFC 8628): the user opens
/// `verificationURI` there and types `userCode`.
public nonisolated struct OIDCDeviceAuthorization: Hashable, Sendable {
    public var deviceCode: String
    public var userCode: String
    public var verificationURI: URL
    /// The same page with the code filled in, for a QR code.
    public var verificationURIComplete: URL?
    public var expiresAt: Date
    /// How often to ask whether the user has approved.
    public var interval: Duration
}
