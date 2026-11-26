//
//  WebSignIn.swift
//  Consolation
//
//  The system's sign-in browser sheet (Mac, iPhone, iPad), private: it shares no cookies with the user's browser and
//  keeps none. It returns the redirect the provider sent to the app's own scheme.
//

#if !os(tvOS)
import AuthenticationServices
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum WebSignIn {
    /// Opens `url` and waits for the redirect to `callbackScheme`. Throws `WebSignInError.cancelled` when the
    /// user closes the sheet.
    static func open(_ url: URL, callbackScheme: String) async throws -> URL {
        let anchor = WebSignInAnchor()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let made = ASWebAuthenticationSession(url: url, callback: .customScheme(callbackScheme)) { url, error in
                    if let url {
                        continuation.resume(returning: url)
                    } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                        continuation.resume(throwing: WebSignInError.cancelled)
                    } else {
                        continuation.resume(throwing: WebSignInError.failed)
                    }
                }
                made.presentationContextProvider = anchor
                made.prefersEphemeralWebBrowserSession = true
                anchor.session = made
                if !made.start() { continuation.resume(throwing: WebSignInError.failed) }
            }
        } onCancel: {
            Task { @MainActor in anchor.session?.cancel() }
        }
    }
}

private final class WebSignInAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    /// The sheet on screen, so a cancelled sign-in can close it.
    var session: ASWebAuthenticationSession?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if os(macOS)
        NSApp.keyWindow ?? ASPresentationAnchor()
        #else
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
            ?? ASPresentationAnchor()
        #endif
    }
}
#endif
