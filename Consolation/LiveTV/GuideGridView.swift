//
//  GuideGridView.swift
//  Consolation
//
//  The Live TV guide: a row per channel, its programmes laid out by time under the half-hour header. The grid shows
//  whole half-hours that fill its width and steps through time (it doesn't scroll sideways): the header's buttons or
//  a sideways drag on Mac, iPad and iPhone; on Apple TV, moving right past a row's last programme or left before its
//  first. A programme opens its details, where it can be recorded; a channel plays.
//

import MediaSourceKit
import SwiftUI

/// What has focus in the grid.
enum GuideFocus: Hashable {
    case channel(String)
    case cell(channel: String, cell: String)
}

struct GuideGridView: View {
    let channels: [LiveChannel]
    let onPlay: (LiveChannel) -> Void
    let onToggleFavorite: (LiveChannel) -> Void
    /// While something plays: adds the channel as a multi-view tile.
    var onAddToMultiView: ((LiveChannel) -> Void)?

    @Environment(GuideModel.self) private var guide
    @Environment(ShellModel.self) private var shell
    @Environment(\.shellLayout) private var layout
    /// Half-hours after the one that contains now.
    @State private var offset = 0
    @State private var gridWidth: CGFloat = 0
    @State private var selection: GuideSelection?
    @FocusState private var focus: GuideFocus?
    @State private var lastFocus: GuideFocus?
    @State private var focusMovedAt = Date.distantPast

    private var isTelevision: Bool { layout == .television }
    private var channelWidth: CGFloat { isTelevision ? 400 : 220 }
    private var rowHeight: CGFloat { isTelevision ? 92 : 54 }
    /// Whole half-hours that fit the grid's width, each at least the header's usual width.
    private var slotCount: Int { max(2, Int(gridWidth / (isTelevision ? 300 : 180))) }
    private var slotWidth: CGFloat { max(gridWidth, 1) / CGFloat(slotCount) }
    private var lastOffset: Int { max(GuideModel.slotCount - slotCount, 0) }

    /// Apple TV: while the grid shows a later time, its channel cells take no focus, so moving left steps back
    /// through time instead of leaving the programmes.
    private var locksChannels: Bool {
        #if os(tvOS)
        offset > 0
        #else
        false
        #endif
    }

    var body: some View {
        TimelineView(.everyMinute) { context in
            let span = GuideSpan(now: context.date, offset: offset, slotCount: slotCount)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    controls(span).frame(width: channelWidth)
                    GuideTimeHeader(span: span, fittedSlotWidth: slotWidth)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
                }
                Divider()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(channels) { channel in
                            row(channel, span: span, now: context.date)
                        }
                    }
                }
                .sidewaysDrag { steps in shift(by: steps) } slotWidth: { slotWidth }
            }
        }
        .onChange(of: focus) { _, new in
            focusMovedAt = .now
            if let new { lastFocus = new }
        }
        .reportsPlayableFocus(focusedChannelPlays, in: .liveTV)
        // The pill handing focus back (Apple TV): the cell or channel last focused, else the first channel.
        .onChange(of: shell.contentFocusRequest) { restoreFocus() }
        .backReturnsToNow(offset > 0) { backToNow() }
        .sheet(item: $selection) { picked in
            GuideAiringSheet(selection: picked, onWatch: onPlay)
        }
    }

    // MARK: - Header controls

    /// The day the span starts on, and (Mac, iPad, iPhone) the buttons that step through time.
    private func controls(_ span: GuideSpan) -> some View {
        HStack(spacing: 6) {
            Text(span.start, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            #if !os(tvOS)
            Button("Now") { backToNow() }
                .disabled(offset == 0)
                .accessibilityIdentifier("guide.now")
            Button("Earlier", systemImage: "chevron.left") { shift(by: -(slotCount - 1)) }
                .labelStyle(.iconOnly)
                .disabled(offset == 0)
                .accessibilityIdentifier("guide.earlier")
            Button("Later", systemImage: "chevron.right") { shift(by: slotCount - 1) }
                .labelStyle(.iconOnly)
                .disabled(offset >= lastOffset)
                .accessibilityIdentifier("guide.later")
            #endif
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
    }

    // MARK: - Rows

    private func row(_ channel: LiveChannel, span: GuideSpan, now: Date) -> some View {
        let cells = span.cells(for: guide.listing(for: channel))
        let ends = RowEnds(first: cells.first { $0.airing != nil }?.id, last: cells.last { $0.airing != nil }?.id)
        return HStack(spacing: 0) {
            Button { onPlay(channel) } label: {
                GuideChannelLabel(channel: channel)
            }
            .buttonStyle(GuideCellStyle())
            .frame(width: channelWidth)
            .focused($focus, equals: .channel(channel.id))
            .disabled(locksChannels)
            .contextMenu {
                ChannelContextMenu(channel: channel, channels: channels, onPlay: onPlay,
                                   onToggleFavorite: onToggleFavorite, onAddToMultiView: onAddToMultiView)
            }
            .accessibilityIdentifier("guide.channel.\(channel.guideNumber)")
            ForEach(Array(cells.enumerated()), id: \.element.id) { index, cell in
                cellView(cell, channel: channel, now: now)
                    .frame(width: slotWidth * cell.length / GuideSpan.slotLength)
                    .accessibilityIdentifier("guide.cell.\(channel.guideNumber).\(index)")
                    .edgeMoves { direction in
                        move(direction, from: cell, on: channel, ends: ends, span: span)
                    }
            }
        }
        .frame(height: rowHeight)
    }

    @ViewBuilder
    private func cellView(_ cell: GuideCell, channel: LiveChannel, now: Date) -> some View {
        if let airing = cell.airing {
            Button { selection = GuideSelection(channel: channel, airing: airing) } label: {
                GuideCellView(cell: cell, now: now)
            }
            .buttonStyle(GuideCellStyle(isOnNow: cell.isOn(at: now)))
            .focused($focus, equals: .cell(channel: channel.id, cell: cell.id))
        } else {
            GuideCellView(cell: cell, now: now)
        }
    }

    // MARK: - Moving through time

    private func shift(by steps: Int) {
        let next = min(max(offset + steps, 0), lastOffset)
        guard next != offset else { return }
        withAnimation(.snappy(duration: 0.2)) { offset = next }
    }

    /// Back to the current half-hour, with focus on the row's first programme.
    private func backToNow() {
        guard offset != 0 else { return }
        let row: String? = switch focus ?? lastFocus {
        case .cell(let channel, _), .channel(let channel): channel
        case nil: nil
        }
        withAnimation(.snappy(duration: 0.2)) { offset = 0 }
        guard let row, let channel = channels.first(where: { $0.id == row }) else { return }
        let span = GuideSpan(now: .now, offset: 0, slotCount: slotCount)
        guard let cell = span.cells(for: guide.listing(for: channel)).first(where: { $0.airing != nil }) else {
            focus = .channel(row)
            return
        }
        focus = .cell(channel: row, cell: cell.id)
    }

    /// Apple TV: a move while a row's first or last programme has focus steps the grid through time. The press that
    /// brought focus to that programme doesn't count.
    private func move(_ direction: GuideMove, from cell: GuideCell, on channel: LiveChannel, ends: RowEnds,
                      span: GuideSpan) {
        guard focus == .cell(channel: channel.id, cell: cell.id),
              Date.now.timeIntervalSince(focusMovedAt) > 0.2 else { return }
        switch direction {
        case .later where cell.id == ends.last:
            shift(by: span.stepsLater(past: cell))
        case .earlier where cell.id == ends.first && offset > 0:
            shift(by: -span.stepsEarlier(before: cell))
        default:
            break
        }
    }

    private func restoreFocus() {
        if case .channel(let channel)? = lastFocus, !locksChannels, channels.contains(where: { $0.id == channel }) {
            focus = lastFocus
        } else if case .cell(let channel, _)? = lastFocus, channels.contains(where: { $0.id == channel }) {
            focus = lastFocus
        } else if let first = channels.first, !locksChannels {
            focus = .channel(first.id)
        }
    }

    /// The focused channel cell's channel can play (protected channels can't), for the multi-view hint.
    private var focusedChannelPlays: Bool {
        guard case .channel(let focused)? = focus, let channel = channels.first(where: { $0.id == focused })
        else { return false }
        return !channel.isProtected
    }
}

/// A row's first and last programme cells in view.
private struct RowEnds {
    let first: String?
    let last: String?
}

/// A sideways move at the edge of a guide row.
enum GuideMove {
    case earlier
    case later
}

private extension View {
    /// Apple TV: reports left and right presses while this cell has focus.
    @ViewBuilder
    func edgeMoves(_ action: @escaping (GuideMove) -> Void) -> some View {
        #if os(tvOS)
        onMoveCommand { direction in
            switch direction {
            case .left: action(.earlier)
            case .right: action(.later)
            default: break
            }
        }
        #else
        self
        #endif
    }

    /// Apple TV: while the grid shows a later time, Back returns it to now (and only then opens the menu).
    @ViewBuilder
    func backReturnsToNow(_ isLater: Bool, _ action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        onExitCommand(perform: isLater ? action : nil)
        #else
        self
        #endif
    }

    /// Mac, iPad and iPhone: a mostly sideways drag steps the grid by the half-hours it covered.
    @ViewBuilder
    func sidewaysDrag(_ action: @escaping (Int) -> Void, slotWidth: @escaping () -> CGFloat) -> some View {
        #if os(tvOS)
        self
        #else
        simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let across = drag.translation.width
            guard abs(across) > abs(drag.translation.height) * 1.5 else { return }
            let steps = Int((-across / max(slotWidth(), 1)).rounded())
            if steps != 0 { action(steps) }
        })
        #endif
    }
}
