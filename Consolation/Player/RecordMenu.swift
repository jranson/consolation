//
//  RecordMenu.swift
//  Consolation
//
//  The controls' Record menu, while a server's live channel plays something its DVR can record
//  (`RecordingController`): record the program from its start or from now, or the series; once it records, stop or
//  record 30 more minutes. The button turns red while it records, and a REC badge shows with the controls. A refused
//  press (no free tuner, a full disk) explains itself in an alert.
//

import MediaSourceKit
import SwiftUI

struct RecordMenu: View {
    @Environment(RecordingController.self) private var recorder

    var body: some View {
        if let options = recorder.options {
            Menu {
                Section(options.program.fullTitle) {
                    if let recording = recorder.recording {
                        Button(recording.state == .scheduled ? "Cancel Recording" : "Stop Recording",
                               systemImage: "stop.circle", role: .destructive) {
                            Task { await recorder.stop() }
                        }
                        .accessibilityIdentifier("player.record.stop")
                        Button("Record 30 More Minutes", systemImage: "clock.badge.plus") {
                            Task { await recorder.extend() }
                        }
                        .accessibilityIdentifier("player.record.extend")
                    } else {
                        if options.canRecordProgram {
                            Button("Record from the Start", systemImage: "record.circle") {
                                Task { await recorder.record(from: .programStart) }
                            }
                            .accessibilityIdentifier("player.record.program")
                        }
                        Button("Record from Now", systemImage: "smallcircle.filled.circle") {
                            Task { await recorder.record(from: .now) }
                        }
                        .accessibilityIdentifier("player.record.now")
                        if options.canRecordSeries {
                            Button("Record Series", systemImage: "square.stack.3d.down.right") {
                                Task { await recorder.recordSeries() }
                            }
                            .accessibilityIdentifier("player.record.series")
                        }
                    }
                }
            } label: {
                icon
            }
            .playerControlStyle()
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(recorder.isSending)
            .accessibilityLabel(recorder.isRecording ? "Recording" : "Record")
            .accessibilityIdentifier("player.record")
        }
    }

    /// Red while the DVR has a recording of what plays.
    @ViewBuilder private var icon: some View {
        if recorder.recording == nil {
            PlayerControlIcon(systemName: "record.circle")
        } else {
            PlayerControlIcon(systemName: "record.circle.fill").foregroundStyle(.red)
        }
    }
}

extension View {
    /// Follows the playing item for the Record menu, shows the REC badge with the controls, and explains a refused
    /// press.
    func liveRecording() -> some View {
        modifier(LiveRecordingModifier())
    }
}

private struct LiveRecordingModifier: ViewModifier {
    @Environment(PlayerSession.self) private var session
    @Environment(RecordingController.self) private var recorder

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
            .animation(.smooth(duration: 0.25), value: recorder.isRecording)
            .task(id: RecordingFollowKey(item: session.item, isMultiView: session.isMultiView)) {
                await recorder.follow(session)
            }
            .alert(recorder.problem?.title ?? "", isPresented: Binding(get: { recorder.problem != nil },
                                                                       set: { if !$0 { recorder.problem = nil } }),
                   presenting: recorder.problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { problem in
                Text(problem.message)
            }
    }

    #if os(tvOS)
    static let topInset: CGFloat = 40
    static let leadingInset: CGFloat = 100
    #else
    static let topInset: CGFloat = 24
    static let leadingInset: CGFloat = 24
    #endif
}

/// A red dot and REC, while the DVR records what plays.
private struct RecordingBadge: View {
    var body: some View {
        Label {
            Text("REC")
        } icon: {
            Circle().fill(.red).frame(width: 12, height: 12)
        }
        .font(.headline.weight(.bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recording")
        .accessibilityIdentifier("player.recordingBadge")
    }
}

/// What `RecordingController.follow(_:)` restarts for.
private struct RecordingFollowKey: Equatable {
    let item: PlayingItem?
    let isMultiView: Bool
}
