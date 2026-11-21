//
//  LibraryItemRow.swift
//  Consolation
//
//  One row of a library's Menu view: the server's artwork when it has some (a recording's thumbnail), otherwise a
//  symbol for the kind of item; the title and what it is; and for a live channel with guide data, what is on now,
//  how long it has left and what comes next, kept current by the minute.
//

import MediaSourceKit
import SwiftUI

extension MediaItem {
    /// Folders, series and seasons open in place; everything else plays.
    var opensInPlace: Bool {
        switch kind {
        case .folder, .series, .season: true
        default: false
        }
    }
}

struct LibraryItemRow: View {
    let item: MediaItem
    let isStarting: Bool
    let action: () -> Void

    @Environment(\.shellLayout) private var layout

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                LibraryRowArtwork(url: VideoCard.make(from: item).artworkURL, symbol: symbol)
                if let guide = item.guide, layout != .compact {
                    // Wide screens: the channel, what's on and what's next side by side, two lines each.
                    LibraryChannelColumns(name: item.title, number: channelNumber, guide: guide)
                } else if let guide = item.guide {
                    // Narrow screens: the number beside the name, then now and next.
                    VStack(alignment: .leading, spacing: 2) {
                        Text([channelNumber, item.title].compactMap(\.self).joined(separator: "  ")).lineLimit(1)
                        LibraryGuideLines(guide: guide)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).lineLimit(1)
                        if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                Spacer(minLength: 8)
                if isStarting {
                    ProgressView()
                } else if isRecordingNow {
                    Label("Recording", systemImage: "record.circle").labelStyle(.titleAndIcon)
                        .font(.caption).foregroundStyle(.red)
                } else if item.opensInPlace {
                    Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var channelNumber: String? {
        if case let .channel(number, _, _, _) = item.kind { return number }
        return nil
    }

    private var isRecordingNow: Bool {
        if case .recording(_, _, true, _) = item.kind { return true }
        return false
    }

    private var symbol: String {
        switch item.kind {
        case .channel: "antenna.radiowaves.left.and.right"
        case .recording: "record.circle"
        case .movie: "film"
        case .episode: "tv"
        case .folder, .series, .season: "folder"
        case .file, .clip: "play.rectangle"
        }
    }

    private var detail: String? {
        switch item.kind {
        case let .channel(number, _, _, _): number
        case let .recording(_, recordedAt, _, channel):
            // The episode's own title first ("Grand Prix de France - Women's Free Skate"), then where and when.
            [item.subtitle, channel, recordedAt?.formatted(date: .abbreviated, time: .shortened)]
                .compactMap(\.self).joined(separator: " · ")
        default: item.subtitle
        }
    }
}

/// The server's artwork in a 16:9 box, or the item's symbol. Artwork loads only when `VideoCard` allows it (the
/// server's own origin, no auth header), like Home's cards.
private struct LibraryRowArtwork: View {
    let url: URL?
    let symbol: String

    private static var width: CGFloat {
        #if os(tvOS)
        160
        #else
        80
        #endif
    }

    var body: some View {
        if let url {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Image(systemName: symbol).foregroundStyle(.secondary)
                }
            }
            .frame(width: Self.width, height: Self.width * 9 / 16)
            .background(.quaternary)
            .clipShape(.rect(cornerRadius: 6))
            .accessibilityHidden(true)
        } else {
            Image(systemName: symbol).frame(width: 28)
        }
    }
}

/// "Now: College Football: Valley at Ridge · 1 hr 22 min left" and "Next at 9:30 PM: Quiz Night".
struct LibraryGuideLines: View {
    let guide: ChannelGuide

    var body: some View {
        TimelineView(.everyMinute) { context in
            if let slot = guide.slot(at: context.date) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.nowLine(slot.now, at: context.date))
                        .lineLimit(1)
                    if let next = slot.next {
                        Text(Self.nextLine(next)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .font(.caption)
            }
        }
    }

    static func nowLine(_ programme: ChannelGuide.Programme, at date: Date) -> String {
        String(localized: "Now: \(programme.fullTitle) · \(timeLeft(programme, at: date))")
    }

    static func nextLine(_ programme: ChannelGuide.Programme) -> String {
        // The time first: a title can end in a time of its own ("CBS Colorado at 10PM").
        String(localized: "Next at \(startTime(programme)): \(programme.fullTitle)")
    }

    /// "1 hr, 22 min left", or "ending" in its last minute.
    static func timeLeft(_ programme: ChannelGuide.Programme, at date: Date) -> String {
        let left = programme.remaining(at: date)
        guard left >= .seconds(60) else { return String(localized: "ending") }
        let remaining = left.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        return String(localized: "\(remaining) left")
    }

    static func startTime(_ programme: ChannelGuide.Programme) -> String {
        programme.start.formatted(date: .omitted, time: .shortened)
    }
}

/// Wide screens: a channel row in three columns of two lines each. The channel's name over its number; what's on
/// over a progress bar and its time left; what's next over when it starts.
private struct LibraryChannelColumns: View {
    let name: String
    let number: String?
    let guide: ChannelGuide

    @Environment(\.shellLayout) private var layout

    private var isTelevision: Bool { layout == .television }

    var body: some View {
        HStack(alignment: .top, spacing: isTelevision ? 40 : 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                if let number { Text(number).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(width: isTelevision ? 260 : 150, alignment: .leading)
            TimelineView(.everyMinute) { context in
                let slot = guide.slot(at: context.date)
                HStack(alignment: .top, spacing: isTelevision ? 40 : 20) {
                    Group {
                        if let now = slot?.now { nowColumn(now, at: context.date) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        if let next = slot?.next { nextColumn(next) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func nowColumn(_ now: ChannelGuide.Programme, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(now.fullTitle).lineLimit(1)
            HStack(spacing: 10) {
                GuideProgressBar(fraction: now.fraction(at: date), width: isTelevision ? 90 : 50)
                Text(LibraryGuideLines.timeLeft(now, at: date))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func nextColumn(_ next: ChannelGuide.Programme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(next.fullTitle).lineLimit(1).foregroundStyle(.secondary)
            Text("Next at \(LibraryGuideLines.startTime(next))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// How far through its programme a channel is: a thin bar in the row's own colors, so it reads on a focused row too.
struct GuideProgressBar: View {
    let fraction: Double
    let width: CGFloat
    var height: CGFloat = 4

    var body: some View {
        Capsule()
            .fill(.secondary.opacity(0.35))
            .frame(width: width, height: height)
            .overlay(alignment: .leading) {
                Capsule().fill(.primary).frame(width: width * fraction, height: height)
            }
            .accessibilityHidden(true)
    }
}
