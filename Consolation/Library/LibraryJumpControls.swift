//
//  LibraryJumpControls.swift
//  Consolation
//
//  Ways around a long folder: a row of quick filters with the sort menu above the list or Grid, and a fast-scroll
//  index along its trailing edge. Touch and the Mac tap or drag the index; Apple TV reaches its row of buttons with a
//  swipe right, and Select jumps there.
//

import SwiftUI

/// The quick filters and the sort menu, above a folder's list.
struct LibraryArrangementBar: View {
    @Binding var filter: LibraryFilter
    let sort: LibrarySort
    let setSort: @MainActor @Sendable (LibrarySort) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(LibraryFilter.allCases) { option in
                    Button {
                        filter = option
                    } label: {
                        #if os(tvOS)
                        // Apple TV's own button look, which lifts on focus; the selected filter has a checkmark.
                        Label { Text(option.label) } icon: {
                            Image(systemName: "checkmark").opacity(filter == option ? 1 : 0)
                        }
                        #else
                        Text(option.label)
                        #endif
                    }
                    .libraryChipStyle(isSelected: filter == option)
                    .accessibilityAddTraits(filter == option ? .isSelected : [])
                    .accessibilityIdentifier("library.filter.\(option.rawValue)")
                }
                Menu {
                    Picker("Sort By", selection: Binding(get: { sort }, set: setSort)) {
                        ForEach(LibrarySort.allCases) { option in
                            Label { Text(option.label) } icon: { Image(systemName: option.systemImage) }
                                .tag(option)
                        }
                    }
                } label: {
                    Label { Text("Sort: \(Text(sort.label))") } icon: { Image(systemName: "arrow.up.arrow.down") }
                }
                .accessibilityIdentifier("library.sort")
            }
            #if os(tvOS)
            .padding(.vertical, 12)
            #endif
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

extension View {
    /// Mac, iPad and iPhone: a filter chip, tinted while selected. Apple TV keeps its own button look.
    @ViewBuilder
    fileprivate func libraryChipStyle(isSelected: Bool) -> some View {
        #if os(tvOS)
        self
        #else
        buttonStyle(LibraryChipStyle(isSelected: isSelected))
        #endif
    }
}

#if !os(tvOS)
private struct LibraryChipStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(isSelected ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.capsule)
    }
}
#endif

/// The fast-scroll index: each section's short name, top to bottom. `jump` scrolls to a section.
struct LibrarySectionIndex: View {
    let sections: [LibrarySection]
    let jump: (LibrarySection) -> Void

    #if os(tvOS)
    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                ForEach(sections) { section in
                    Button(section.indexLabel) { jump(section) }
                        .font(.caption)
                        .accessibilityLabel(section.title)
                        .accessibilityIdentifier("library.index.\(section.id)")
                }
            }
            .padding(.vertical, 12)
        }
        .scrollClipDisabled()
        .frame(width: 150)
        .focusSection()
    }
    #else
    @State private var lastJump: String?

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                ForEach(sections) { section in
                    Text(section.indexLabel)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, maxHeight: 22)
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                jumpToSection(at: value.location.y, height: proxy.size.height)
            }.onEnded { _ in lastJump = nil })
        }
        .frame(width: 44)
        .foregroundStyle(.tint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Section Index")
        .accessibilityIdentifier("library.index")
    }

    /// The section under `offset` of the index's `height`; each jump happens once per section while dragging.
    private func jumpToSection(at offset: CGFloat, height: CGFloat) {
        guard !sections.isEmpty, height > 0 else { return }
        let rowHeight = min(22, height / CGFloat(sections.count))
        let top = (height - rowHeight * CGFloat(sections.count)) / 2
        let index = min(max(Int((offset - top) / rowHeight), 0), sections.count - 1)
        let section = sections[index]
        guard section.id != lastJump else { return }
        lastJump = section.id
        jump(section)
    }
    #endif
}

/// A folder's sort and filter together, which Grid view rearranges its shelves for.
struct LibraryArrangementKey: Equatable {
    let sort: LibrarySort
    let filter: LibraryFilter
}

#if os(tvOS)
/// Apple TV's Grid view: the sort and filter choosers its long-press menu opens, as the system's action sheets.
struct LibraryArrangementDialogs: ViewModifier {
    @Binding var choosesSort: Bool
    @Binding var choosesFilter: Bool
    @Binding var filter: LibraryFilter
    let sort: LibrarySort
    let setSort: (LibrarySort) -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Sort By", isPresented: $choosesSort, titleVisibility: .visible) {
                ForEach(LibrarySort.allCases) { option in
                    Button(option.label) { setSort(option) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Now sorted by \(Text(sort.label)).")
            }
            .confirmationDialog("Show", isPresented: $choosesFilter, titleVisibility: .visible) {
                ForEach(LibraryFilter.allCases) { option in
                    Button(option.label) { filter = option }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Now showing \(Text(filter.label)).")
            }
    }
}
#endif
