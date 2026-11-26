//
//  GuideCellView.swift
//  Consolation
//
//  One cell of the guide grid: a programme's title and episode or times, a red dot while a DVR has it scheduled or
//  recording, and "New" for a first run. A stretch without guide data is a plain, dimmed cell.
//

import MediaSourceKit
import SwiftUI

struct GuideCellView: View {
    let cell: GuideCell
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if cell.startsEarlier {
                    Image(systemName: "chevron.left").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
                Text(cell.airing?.program.title ?? String(localized: "No Data"))
                    .font(.callout.weight(cell.airing == nil ? .regular : .semibold))
                    .lineLimit(1)
                if cell.airing?.recordingID != nil {
                    Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(.red)
                        .accessibilityHidden(true)
                }
                if cell.airing?.isNew == true {
                    Text("New").font(.caption2.weight(.bold)).foregroundStyle(.secondary).fixedSize()
                }
            }
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .opacity(cell.airing == nil ? 0.5 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    /// The episode's own title, else the programme's times.
    private var detail: String? {
        guard let airing = cell.airing else { return nil }
        return airing.program.episodeTitle ?? Self.times(airing.program)
    }

    static func times(_ program: ChannelGuide.Programme) -> String {
        let style = Date.FormatStyle.dateTime.hour().minute()
        return "\(program.start.formatted(style)) – \(program.end.formatted(style))"
    }

    private var accessibilityText: String {
        guard let airing = cell.airing else { return String(localized: "No guide data") }
        var parts = [airing.program.fullTitle, Self.times(airing.program)]
        if cell.isOn(at: now) { parts.append(String(localized: "on now")) }
        if airing.recordingID != nil { parts.append(String(localized: "set to record")) }
        return parts.joined(separator: ", ")
    }
}

/// How a guide cell or the grid's channel cell looks as a button: a rounded tile, tinted for what is on now, white
/// with dark text under Apple TV's focus.
struct GuideCellStyle: ButtonStyle {
    var isOnNow = false

    func makeBody(configuration: Configuration) -> some View {
        GuideCellBody(configuration: configuration, isOnNow: isOnNow)
    }
}

private struct GuideCellBody: View {
    let configuration: ButtonStyleConfiguration
    let isOnNow: Bool
    @Environment(\.isFocused) private var isFocused

    private var showsFocus: Bool {
        #if os(tvOS)
        isFocused
        #else
        false
        #endif
    }

    var body: some View {
        configuration.label
            .foregroundStyle(showsFocus ? Color.black : Color.primary)
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(showsFocus ? AnyShapeStyle(.white)
                          : isOnNow ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.fill.quaternary))
            }
            .padding(2)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.smooth(duration: 0.12), value: showsFocus)
    }
}

/// The grid's channel cell: number, name and favorite mark.
struct GuideChannelLabel: View {
    let channel: LiveChannel

    var body: some View {
        HStack(spacing: 8) {
            Text(channel.guideNumber).font(.body.monospacedDigit().bold()).lineLimit(1).fixedSize()
            Text(channel.name).lineLimit(1)
            Spacer(minLength: 0)
            if channel.isProtected {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                    .accessibilityLabel("Protected (DRM)")
            }
            if let symbol = channel.favorite.systemImage {
                Image(systemName: symbol).font(.caption).foregroundStyle(.pink)
                    .accessibilityLabel("Favorite")
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
