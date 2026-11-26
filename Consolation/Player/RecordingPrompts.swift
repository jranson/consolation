//
//  RecordingPrompts.swift
//  Consolation
//
//  What the player shows around the Record menu: the REC badge with the controls, an alert for a refused press, the
//  conflict sheet (no tuner is free then; the program's other airings can be recorded instead), the offer to watch
//  the server's stream once it records a channel played straight from a tuner, and a short notice when a recording
//  fails.
//

import MediaSourceKit
import SwiftUI

extension View {
    /// Follows the playing item for the Record menu and shows its badge, alerts and sheets.
    func liveRecording() -> some View {
        modifier(LiveRecordingModifier())
    }
}

private struct LiveRecordingModifier: ViewModifier {
    @Environment(PlayerSession.self) private var session
    @Environment(RecordingController.self) private var recorder
    @Environment(SourceRegistry.self) private var registry

    func body(content: Content) -> some View {
        @Bindable var recorder = recorder
        content
            .overlay(alignment: .topLeading) {
                if recorder.isRecording, session.controlsVisible, !session.isMultiView,
                   session.enteredDigits.isEmpty {
                    RecordingBadge()
                        .padding(.top, Self.topInset)
                        .padding(.leading, Self.leadingInset)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                if let notice = recorder.notice, session.multiViewNotice == nil {
                    PlayerNotice(text: notice).transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.25), value: recorder.isRecording)
            .animation(.smooth(duration: 0.25), value: recorder.notice)
            // The target tile's item: in multi-view the menu records the front or focused tile.
            .task(id: session.item) { await recorder.follow(session.item) }
            .alert(recorder.problem?.title ?? "", isPresented: Binding(get: { recorder.problem != nil },
                                                                       set: { if !$0 { recorder.problem = nil } }),
                   presenting: recorder.problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { problem in
                Text(problem.message)
            }
            .alert("Watch the Server's Stream?", isPresented: Binding(get: { recorder.handOff != nil },
                                                                      set: { if !$0 { recorder.handOff = nil } }),
                   presenting: recorder.handOff) { _ in
                Button("Watch Its Stream") {
                    Task { await session.switchToServerStream(recorder) }
                }
                .accessibilityIdentifier("player.handOff.switch")
                Button("Keep Watching Here", role: .cancel) {}
            } message: { offer in
                Text(handOffMessage(offer))
            }
            .sheet(item: $recorder.conflict) { conflict in
                RecordingConflictSheet(conflict: conflict)
            }
    }

    /// Names the server, and says what switching costs.
    private func handOffMessage(_ offer: RecordingController.HandOff) -> String {
        let server = registry.librarySource(offer.item.source)?.name ?? String(localized: "The server")
        return String(localized: """
            \(server) is recording this channel on a tuner of its own. Watching its stream instead frees the tuner \
            this app is using. Its stream runs a few seconds behind.
            """)
    }

    #if os(tvOS)
    static let topInset: CGFloat = 40
    static let leadingInset: CGFloat = 100
    #else
    static let topInset: CGFloat = 24
    static let leadingInset: CGFloat = 24
    #endif
}

/// No tuner is free when the program airs: what holds the tuners, and the program's other airings to record instead.
struct RecordingConflictSheet: View {
    @Environment(RecordingController.self) private var recorder
    @Environment(\.dismiss) private var dismiss
    let conflict: RecordingController.Conflict

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        if !conflict.program.isEmpty {
                            Text(conflict.program).font(.headline)
                        }
                        Text(explanation).foregroundStyle(.secondary)
                    }
                }
                Section("Record Another Airing") {
                    ForEach(conflict.details.alternatives) { alternative in
                        Button {
                            Task { await recorder.record(alternative) }
                        } label: {
                            AlternativeRow(alternative: alternative)
                        }
                        .accessibilityIdentifier("recording.conflict.alternative")
                    }
                }
                #if os(tvOS)
                Section {
                    Button("Don't Record", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("recording.conflict.cancel")
                }
                #endif
            }
            .navigationTitle("No Tuner Is Free")
            #if !os(tvOS)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Don't Record") { dismiss() }
                        .accessibilityIdentifier("recording.conflict.cancel")
                }
            }
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
        .accessibilityIdentifier("recording.conflict")
    }

    /// The server's own words, then what holds the tuners.
    private var explanation: String {
        let holding = conflict.details.conflicting
        let recordingThen = holding.isEmpty ? nil
            : String(localized: "Recording then: \(holding.formatted(.list(type: .and))).")
        let text = [conflict.details.detail, recordingThen].compactMap(\.self).joined(separator: "\n")
        return text.isEmpty ? String(localized: "Every tuner is recording something else then.") : text
    }
}

private struct AlternativeRow: View {
    let alternative: RecordingAlternative

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(alternative.program.start.formatted(date: .complete, time: .shortened))
            if let channel = alternative.channelName {
                Text(channel).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}
