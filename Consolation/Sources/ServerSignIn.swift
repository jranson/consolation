//
//  ServerSignIn.swift
//  Consolation
//
//  Signing in to a Bullpen server that asks for it. The server's catalog names an OpenID Connect provider; the user
//  signs in there, in a private browser sheet (Mac, iPhone, iPad: Authorization Code with PKCE) or by entering a code
//  on another device (Apple TV: the Device Authorization Grant). The refresh token is kept in the Keychain; the
//  access token goes only to that server. Nothing here runs until the user presses Sign In.
//

import Foundation
import MediaSourceKit
import Observation

@Observable
final class ServerSignIn {
    enum Phase: Equatable {
        case idle
        /// Reading the provider, or waiting for the browser.
        case working
        /// Apple TV: the code to enter on another device.
        case code(OIDCDeviceAuthorization)
        case failed(String)
    }

    /// The OAuth client this app is at every provider: a public client (no secret) the server's owner registers.
    static let clientID = AppIdentifier.nameSlug
    /// `record` includes `watch`; `offline_access` asks for the refresh token.
    static let scopes = ["openid", "offline_access", "record"]
    /// The private-use scheme the browser sheet returns to (RFC 8252), and the redirect URI registered with it.
    static let callbackScheme = AppIdentifier.defaultBundleID
    static let redirectURI = callbackScheme + ":/oauth"

    private(set) var phase = Phase.idle
    /// The server being signed in to.
    private(set) var server: SourceID?
    @ObservationIgnored private var task: Task<Void, Never>?

    var deviceCode: OIDCDeviceAuthorization? {
        if case .code(let device) = phase { return device }
        return nil
    }

    func signIn(to server: SourceID, registry: SourceRegistry) {
        guard task == nil else { return }
        self.server = server
        phase = .working
        task = Task { [weak self] in
            let outcome = await Self.run(server, registry: registry) { self?.phase = .code($0) }
            self?.task = nil
            self?.phase = outcome
            if outcome == .idle {
                registry.rebuildLibrary(server)
                await registry.refreshLibraries()
                await registry.updateStatuses()
            }
        }
    }

    /// Stops waiting (the code sheet's Cancel).
    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    func signOut(of server: SourceID, registry: SourceRegistry) {
        Task {
            await registry.credentials.removeSignIn(for: server)
            registry.rebuildLibrary(server)
            await registry.updateStatuses()
        }
    }

    private static func run(_ server: SourceID, registry: SourceRegistry,
                            showCode: (OIDCDeviceAuthorization) -> Void) async -> Phase {
        do {
            guard let source = registry.librarySource(server) as? BullpenSource,
                  let issuer = try await source.signInIssuer() else {
                return .failed(String(localized: "This server doesn't ask for sign-in."))
            }
            let fetcher = RemoteDocumentFetcher(userAgent: SourceRegistry.userAgent)
            let client = try await OIDCClient.discover(issuer: issuer, clientID: clientID, scopes: scopes,
                                                       fetcher: fetcher)
            let tokens = try await authorize(client, showCode: showCode)
            try await OIDCSession.save(tokens, from: client, in: registry.credentials.store, source: server)
            return .idle
        } catch is CancellationError {
            return .idle
        } catch WebSignInError.cancelled {
            return .idle
        } catch {
            return Task.isCancelled ? .idle : .failed(message(for: error))
        }
    }

    private static func authorize(_ client: OIDCClient,
                                  showCode: (OIDCDeviceAuthorization) -> Void) async throws -> OIDCTokens {
        #if os(tvOS)
        let device = try await client.startDeviceAuthorization()
        showCode(device)
        return try await client.tokens(for: device)
        #else
        let request = try client.authorizationRequest(redirectURI: redirectURI)
        let callback = try await WebSignIn.open(request.url, callbackScheme: callbackScheme)
        return try await client.tokens(from: callback, for: request)
        #endif
    }

    static func message(for error: any Error) -> String {
        switch error {
        case OIDCError.unsupported:
            String(localized: "The server's sign-in provider doesn't offer a way this device can sign in.")
        case OIDCError.denied:
            String(localized: "Sign-in was declined.")
        case OIDCError.expired:
            String(localized: "The code ran out. Try again.")
        case OIDCError.unreachable(let reason):
            reason
        case OIDCError.refused("no_refresh_token", _):
            String(localized: "The provider didn't let this app stay signed in (no offline access).")
        case OIDCError.refused(let code, let description):
            description ?? String(localized: "The sign-in provider refused (\(code)).")
        case let keychain as KeychainError:
            String(localized: "The sign-in couldn't be saved in the Keychain (error \(keychain.status)).")
        case RemoteDocumentError.unreachable(let reason):
            reason
        default:
            String(localized: "Sign-in didn't work. Check the server's sign-in provider.")
        }
    }
}

/// The browser sheet was closed without signing in.
enum WebSignInError: Error {
    case cancelled
    case failed
}
