//
//  SourceCredentials.swift
//  Consolation
//
//  Secrets for added sources (a Plex token, a Bullpen server's sign-in), in the Keychain under the app's service name, one item per source and
//  label. Never in a configuration document, a URL or a log. Removing a source removes its secrets.
//

import Foundation
import MediaSourceKit

nonisolated struct SourceCredentials: Sendable {
    static let tokenLabel = "token"

    let store: CredentialStore
    private let backing: any CredentialBacking

    init(backing: any CredentialBacking = KeychainCredentialBacking()) {
        self.backing = backing
        store = CredentialStore(service: AppIdentifier.scoped("source"), backing: backing)
    }

    /// The source's token, read at once (sources are built synchronously; a Keychain read is small).
    func token(for source: SourceID) -> String? {
        let account = CredentialStore.account(for: source, label: Self.tokenLabel)
        guard let data = try? backing.secret(service: store.service, account: account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func setToken(_ token: String, for source: SourceID) async throws {
        try await store.set(Data(token.utf8), source: source, label: Self.tokenLabel)
    }

    /// The source's sign-in at its OpenID Connect provider (a Bullpen server that asks for one), read at once.
    func signIn(for source: SourceID) -> OIDCSession.Saved? {
        let account = CredentialStore.account(for: source, label: OIDCSession.credentialLabel)
        guard let data = try? backing.secret(service: store.service, account: account) else { return nil }
        return OIDCSession.saved(from: data)
    }

    func removeSignIn(for source: SourceID) async {
        try? await store.remove(source: source, label: OIDCSession.credentialLabel)
    }

    func removeAll(for source: SourceID) async {
        try? await store.removeAll(for: source)
    }

    /// The identifier Plex servers know this install by, made once.
    static var plexClientIdentifier: String {
        let key = AppIdentifier.scoped("plex.clientIdentifier")
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let made = UUID().uuidString
        UserDefaults.standard.set(made, forKey: key)
        return made
    }

    static var plexClient: PlexClient.Client {
        PlexClient.Client(product: AppIdentifier.name, version: BuildInfo.version, identifier: plexClientIdentifier)
    }
}
