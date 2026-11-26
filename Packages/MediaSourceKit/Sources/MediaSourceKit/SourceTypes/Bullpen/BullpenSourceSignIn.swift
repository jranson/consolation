import Foundation

/// Sign-in on a Bullpen server. A catalog with an `oidc-issuer` relation asks for a token from that OpenID Connect
/// provider; the host signs the user in there (`OIDCClient`) and builds the source with the resulting `OIDCSession`.
/// The token goes to the server's own origin in `Authorization: Bearer` (`AuthorizedFetcher`, the event stream's
/// headers), never in a URL and never to another host.
extension BullpenSource {
    /// The provider the server asks its users to sign in at; nil for an open server. Reads the catalog, which
    /// needs no sign-in.
    public func signInIssuer() async throws -> URL? {
        try await currentCatalog().url(BullpenVocabulary.oidcIssuer)
    }

    /// Whether requests can be made: the server is open, or the user is signed in at the issuer it names (a sign-in
    /// at any other issuer doesn't count, so a server can't borrow a token meant for another).
    func isOpen(_ catalog: APICatalog) -> Bool {
        guard let issuer = catalog.url(BullpenVocabulary.oidcIssuer) else { return true }
        guard let authorization else { return false }
        return OIDCConfiguration.normalized(authorization.issuer) == OIDCConfiguration.normalized(issuer)
    }

    /// A descriptor with the token added where the server's media links want it (`auth.media: bearer`). With
    /// `signed-path` the links carry their own short-lived grant, and an open server needs nothing.
    func authorized(_ descriptor: PlaybackDescriptor) async -> PlaybackDescriptor {
        guard let authorization, await mediaAuthentication() == "bearer" else { return descriptor }
        let headers = await authorization.authorizationHeaders()
        guard !headers.isEmpty else { return descriptor }
        var descriptor = descriptor
        switch descriptor.transport {
        case .hls(let url, let existing) where Self.isSameOrigin(url, client.baseURL):
            descriptor.transport = .hls(url, headers: existing.merging(headers) { _, new in new })
        case .http(let url, let existing) where Self.isSameOrigin(url, client.baseURL):
            descriptor.transport = .http(url, headers: existing.merging(headers) { _, new in new })
        default:
            break
        }
        return descriptor
    }

    private func mediaAuthentication() async -> String? {
        if let mediaAuth { return mediaAuth }
        guard let catalog = try? await currentCatalog(), let server = try? await client.server(catalog)
        else { return nil }
        mediaAuth = server.auth?.media ?? "none"
        return mediaAuth
    }
}
