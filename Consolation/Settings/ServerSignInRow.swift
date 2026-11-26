//
//  ServerSignInRow.swift
//  Consolation
//
//  Settings › Library Servers: Sign In for a Bullpen server that asks for it, and Sign Out once signed in. On Apple TV
//  signing in shows a code (and a QR code) to enter on a phone or computer.
//

import CoreImage
import CoreImage.CIFilterBuiltins
import MediaSourceKit
import SwiftUI

struct ServerSignInRow: View {
    @Environment(SourceRegistry.self) private var registry
    @Environment(ServerSignIn.self) private var signIn
    let server: SourceID

    private var isSignedIn: Bool { registry.signedInSources.contains(server) }
    private var isBusy: Bool { signIn.server == server && signIn.phase != .idle && failure == nil }

    private var failure: String? {
        if signIn.server == server, case .failed(let message) = signIn.phase { return message }
        return nil
    }

    var body: some View {
        if registry.status(of: server) == .authRequired || isBusy || failure != nil {
            HStack {
                Button(isBusy ? "Signing In…" : (isSignedIn ? "Sign In Again" : "Sign In")) {
                    signIn.signIn(to: server, registry: registry)
                }
                .disabled(isBusy)
                .accessibilityIdentifier("settings.server.signIn")
                if let failure { Text(failure).foregroundStyle(.secondary) }
            }
            #if os(tvOS)
            .sheet(isPresented: Binding(get: { signIn.server == server && signIn.deviceCode != nil },
                                        set: { if !$0 { signIn.cancel() } })) {
                if let device = signIn.deviceCode { DeviceCodeSheet(device: device) { signIn.cancel() } }
            }
            #endif
        } else if isSignedIn {
            Button("Sign Out") { signIn.signOut(of: server, registry: registry) }
                .accessibilityIdentifier("settings.server.signOut")
        }
    }
}

/// Apple TV: where to go on another device, and the code to enter there.
struct DeviceCodeSheet: View {
    let device: OIDCDeviceAuthorization
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 28) {
            Text("Sign In on Your Phone or Computer").font(.title2.bold())
            HStack(spacing: 48) {
                if let code = Self.qrCode(for: device.verificationURIComplete ?? device.verificationURI) {
                    Image(decorative: code, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 280, height: 280)
                        .padding(16)
                        .background(.white, in: .rect(cornerRadius: 16))
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text("Scan the code, or open:").foregroundStyle(.secondary)
                    Text(Self.shown(device.verificationURI)).font(.headline)
                    Text("and enter:").foregroundStyle(.secondary)
                    Text(device.userCode)
                        .font(.system(size: 56, weight: .bold).monospaced())
                        .accessibilityIdentifier("signIn.userCode")
                }
            }
            Button("Cancel", role: .cancel, action: cancel)
                .accessibilityIdentifier("signIn.cancel")
        }
        .padding(60)
    }

    /// The address as typed: no scheme.
    static func shown(_ url: URL) -> String {
        let text = url.absoluteString
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) {
            return String(text.dropFirst(prefix.count))
        }
        return text
    }

    static func qrCode(for url: URL) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        return CIContext().createCGImage(scaled, from: scaled.extent)
    }
}
