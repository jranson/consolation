//
//  GuideAiringSheet.swift
//  Consolation
//
//  What the guide knows about one airing, and what can be done with it: watch its channel while it is on, record
//  it, record its series, or cancel its recording.
//

import MediaSourceKit
import SwiftUI

/// The airing a sheet shows, by channel and airing, so the sheet follows the guide as it changes.
struct GuideSelection: Identifiable, Hashable {
    let channel: LiveChannel
    let airing: GuideAiring

    var id: String { channel.key + "|" + airing.id }
}

struct GuideAiringSheet: View {
    @Environment(GuideModel.self) private var guide
    @Environment(\.dismiss) private var dismiss
    let selection: GuideSelection
    let onWatch: (LiveChannel) -> Void

    /// The airing as the guide has it now (after a press), else as it was picked.
    private var airing: GuideAiring {
        guide.listing(for: selection.channel)?.airings.first { $0.id == selection.airing.id } ?? selection.airing
    }

    var body: some View {
        @Bindable var guide = guide
        let airing = airing
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(airing.program.title).font(.title2.bold())
                if let episode = airing.program.episodeTitle {
                    Text(episode).font(.headline).foregroundStyle(.secondary)
                }
            }
            Text(facts(of: airing)).font(.subheadline).foregroundStyle(.secondary)
            if airing.recordingID != nil {
                Label(isOnNow(airing) ? "Recording" : "Set to Record", systemImage: "circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("guide.sheet.recording")
            }
            if let summary = airing.summary {
                Text(summary).fixedSize(horizontal: false, vertical: true)
            }
            actions(for: airing)
        }
        .padding(28)
        .frame(maxWidth: 640, alignment: .leading)
        .disabled(guide.isSending)
        // As tall as what it says, not a full form sheet.
        .presentationSizing(.fitted)
        // No identifier on the container: on Apple TV it would replace the buttons' own.
        .alert(guide.problem?.title ?? "", isPresented: Binding(get: { guide.problem != nil },
                                                                set: { if !$0 { guide.problem = nil } }),
               presenting: guide.problem) { _ in
            Button("OK", role: .cancel) {}
        } message: { problem in
            Text(problem.message)
        }
    }

    @ViewBuilder private func actions(for airing: GuideAiring) -> some View {
        let channel = selection.channel
        VStack(alignment: .leading, spacing: 10) {
            if isOnNow(airing), !channel.isProtected {
                Button("Watch \(channel.displayName)", systemImage: "play.fill") {
                    dismiss()
                    onWatch(channel)
                }
                .accessibilityIdentifier("guide.sheet.watch")
            }
            if airing.recordingID != nil {
                Button(isOnNow(airing) ? "Stop Recording" : "Cancel Recording", systemImage: "stop.circle",
                       role: .destructive) {
                    Task { await guide.cancelRecording(of: airing, on: channel) }
                }
                .accessibilityIdentifier("guide.sheet.cancelRecording")
            } else if airing.recordHandle != nil, airing.program.end > .now {
                Button("Record", systemImage: "record.circle") {
                    Task { await guide.record(airing, on: channel) }
                }
                .accessibilityIdentifier("guide.sheet.record")
                if airing.canRecordSeries {
                    Button("Record Series", systemImage: "rectangle.stack.badge.plus") {
                        Task { await guide.recordSeries(airing, on: channel) }
                    }
                    .accessibilityIdentifier("guide.sheet.recordSeries")
                }
            }
            Button("Close", systemImage: "xmark") { dismiss() }
                .accessibilityIdentifier("guide.sheet.close")
        }
        .padding(.top, 6)
        .sheetButtonStyle()
    }

    private func isOnNow(_ airing: GuideAiring) -> Bool {
        airing.program.start <= .now && .now < airing.program.end
    }

    /// "9.1 KDDD · Sat, Nov 21, 8:00 – 9:00 PM · S2 E8 · New"
    private func facts(of airing: GuideAiring) -> String {
        let day = airing.program.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        var parts = [selection.channel.displayName, "\(day), \(GuideCellView.times(airing.program))"]
        if let episode = airing.episodeLabel { parts.append(episode) }
        if airing.isNew { parts.append(String(localized: "New")) }
        return parts.joined(separator: " · ")
    }
}

private extension View {
    /// Mac, iPad and iPhone: bordered buttons, so the sheet's actions read as buttons. Apple TV's are already.
    @ViewBuilder
    func sheetButtonStyle() -> some View {
        #if os(tvOS)
        self
        #else
        buttonStyle(.bordered).controlSize(.large)
        #endif
    }
}
