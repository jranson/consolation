//
//  MultiViewSettingsSection.swift
//  Consolation
//
//  Settings › Multi-view: how many tuners multi-view leaves for the rest of the household, whether the grid's sound
//  follows focus, and when channels may share a tuner's multiplex.
//

import SwiftUI

struct MultiViewSettingsSection: View {
    @Environment(PlaybackPreferences.self) private var preferences
    @Environment(XMLTVGuideStore.self) private var xmltv

    var body: some View {
        @Bindable var prefs = preferences
        @Bindable var xmltv = xmltv
        Section {
            ValueStepper(title: "Keep tuners free for others", value: $prefs.tunerReserve,
                         range: PlaybackPreferences.tunerReserveRange) { "\($0)" }
            Toggle("Audio follows focus", isOn: $prefs.audioFollowsFocus)
            Picker("Share a tuner between channels", selection: $prefs.multiplexSharing) {
                Text("Never").tag(PlaybackPreferences.MultiplexSharing.never)
                Text("When tuners are short").tag(PlaybackPreferences.MultiplexSharing.whenTunersAreShort)
                Text("Always").tag(PlaybackPreferences.MultiplexSharing.always)
            }
        } header: {
            Text("Multi-view")
        } footer: {
            Text(footer)
        }
        Section {
            TextField("XMLTV guide address", text: $xmltv.address, prompt: Text("http://example.com/guide.xml"))
                .autocorrectionDisabled()
                .xmltvAddressKeyboard()
                .accessibilityIdentifier("settings.xmltvAddress")
            if let note = xmltvNote {
                HStack {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Read Now") { Task { await xmltv.refresh(force: true) } }
                        .disabled(xmltv.status == .loading)
                }
            }
            Toggle("Read the guide over the air", isOn: $prefs.sweepsForGuide)
            Toggle("Show ATSC 3.0 channels", isOn: $prefs.showsATSC3Channels)
        } header: {
            Text("Live TV")
        } footer: {
            Text("""
                Live TV's guide comes from a library server that carries your channels, when you have one. You can \
                also give the address of an XMLTV guide, plain or gzipped: it is read while Live TV shows, at most \
                every 12 hours, kept on this device, and its channels are matched to yours by channel number, name \
                or call sign.

                Stations broadcast about 12 hours of program titles with their signal. To read them, Live TV tunes \
                each station group for about 20 seconds while the app is open and nothing plays, when what it knows \
                runs out within eight hours, and only when two tuners are free beyond those kept free for others. \
                Channels a library server or XMLTV guide already covers are skipped. What it reads stays on this \
                device; nothing is sent anywhere.

                ATSC 3.0 channels play without sound: their AC-4 audio can't be decoded on Apple devices. Channels \
                protected with DRM are listed but can't play. Live TV offers each one's ATSC 1.0 channel, with sound, \
                when it finds one.
                """)
        }
    }

    /// Where the XMLTV guide stands; nil without an address.
    private var xmltvNote: String? {
        guard !xmltv.address.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard xmltv.url != nil else { return String(localized: "That isn't an http or https address.") }
        switch xmltv.status {
        case .idle: return String(localized: "Read the next time Live TV shows.")
        case .loading: return String(localized: "Reading…")
        case let .loaded(date, channels, programmes):
            let time = date.formatted(date: .omitted, time: .shortened)
            guard channels > 0 else { return String(localized: "Read at \(time); none of its channels match yours.") }
            return String(localized: "\(programmes) programs for \(channels) channels, read at \(time).")
        case .failed(let message): return message
        }
    }

    private var footer: String {
        var text = """
            Multi-view tiles leave this many tuners free for other TVs and recordings; the channel you start \
            yourself always plays. Channels broadcast together on one frequency can share a single tuner.
            """
        if preferences.tunerReserve == 0 {
            text += " With none kept free, scheduled recordings on other devices may fail while multi-view runs."
        }
        return text
    }
}

private extension View {
    /// iPhone and iPad: the URL keyboard, without capitals.
    @ViewBuilder
    func xmltvAddressKeyboard() -> some View {
        #if os(iOS)
        keyboardType(.URL).textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}
