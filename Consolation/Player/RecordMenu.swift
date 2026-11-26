//
//  RecordMenu.swift
//  Consolation
//
//  The controls' Record menu, while a server's live channel plays something its DVR can record
//  (`RecordingController`): record the program from its start or from now, or the series; once it records, stop or
//  record 30 more minutes. The button turns red while it records, and a REC badge shows with the controls. A refused
//  press (no free tuner, a full disk) explains itself (`RecordingPrompts.swift`). For a channel played straight from
//  a tuner, the server's channel of the same number is the one recorded, and once it records the menu offers the
//  server's own stream, which frees this app's tuner.
//

import MediaSourceKit
import SwiftUI

struct RecordMenu: View {
    @Environment(RecordingController.self) private var recorder
    @Environment(PlayerSession.self) private var session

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
                        if recorder.isTunerChannel, recorder.isRecording {
                            Button("Watch the Server's Stream", systemImage: "arrow.triangle.swap") {
                                Task { await session.switchToServerStream(recorder) }
                            }
                            .accessibilityIdentifier("player.record.handOff")
                        }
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
                .keepsControlsWhileOpen(session)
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

extension PlayerSession {
    /// Plays the recording server's own stream of the tuner channel in the target tile, which closes the tuner's
    /// stream first and so frees the tuner.
    func switchToServerStream(_ recorder: RecordingController) async {
        if let media = await recorder.serverStream() {
            play(media)
        } else {
            showNotice(String(localized: "The server's stream couldn't be opened."))
        }
    }
}

/// A red dot and REC, while the DVR records what plays.
struct RecordingBadge: View {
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
