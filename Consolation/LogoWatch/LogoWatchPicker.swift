//
//  LogoWatchPicker.swift
//  Consolation
//
//  What Logo Watch found, or has saved: the logos side by side, each a button that checks or unchecks it (Apple TV:
//  left and right move along them, Select checks), and under them how to use the checked ones: mute while they are
//  gone, mute while they show, or cancel. A saved watch shows which of the two it does now. Also what it says when
//  it found nothing.
//

import PlaybackKit
import SwiftUI

struct LogoWatchPicker: View {
    @Environment(LogoWatchController.self) private var logoWatch
    let selection: LogoSelection
    @State private var chosen: Set<UUID> = []

    private var choices: [LogoChoice] { selection.choices }

    var body: some View {
        VStack(spacing: Self.spacing) {
            VStack(spacing: 6) {
                // The picker's identifier sits here: on the whole picker it would replace its buttons' own.
                Text(title).font(.title2.bold())
                    .accessibilityIdentifier("logoWatch.picker")
                Text(choices.count == 1 && selection.isManual ? "Choose when to mute."
                     : "Check the logos to watch for, and choose when to mute.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            ScrollView(.horizontal) {
                HStack(spacing: Self.cardSpacing) {
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                        LogoCard(choice: choice, number: index + 1, isChosen: chosen.contains(choice.id)) {
                            chosen.formSymmetricDifference([choice.id])
                        }
                    }
                }
                .padding(.horizontal, Self.cardSpacing)
                .padding(.vertical, 12)
            }
            // A logo or two sit in the middle; more scroll.
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollClipDisabled()
            #if os(tvOS)
            .frame(maxWidth: .infinity)
            .focusSection()
            #endif
            actions
        }
        .padding(Self.padding)
        #if os(macOS)
        .frame(minWidth: 520)
        #endif
        .onAppear { chosen = selection.chosen }
    }

    private var title: LocalizedStringKey {
        if selection.isEdit { return "Logo Watch" }
        return selection.isManual ? "Logo Marked" : "Logos Found"
    }

    private var actions: some View {
        VStack(spacing: 12) {
            polarityButton("Mute While Gone", .muteWhenAbsent)
                .accessibilityIdentifier("logoWatch.muteWhileAbsent")
            polarityButton("Mute While Shown", .muteWhenPresent)
                .accessibilityIdentifier("logoWatch.muteWhilePresent")
            Button("Cancel", role: .cancel) { logoWatch.cancelDetection() }
                .accessibilityIdentifier("logoWatch.cancel")
        }
        #if os(tvOS)
        // As wide as the logos above, so Down from any of them lands here.
        .frame(maxWidth: .infinity)
        .focusSection()
        #else
        .buttonStyle(.bordered)
        .controlSize(.large)
        #endif
    }

    /// Saves with that answer. The one a saved watch has now carries a check.
    private func polarityButton(_ title: LocalizedStringKey, _ polarity: LogoTemplate.Polarity) -> some View {
        Button {
            logoWatch.choose(chosen, polarity: polarity)
        } label: {
            if selection.polarity == polarity { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
        .disabled(chosen.isEmpty)
        .accessibilityValue(selection.polarity == polarity ? "Current" : "")
    }

    #if os(tvOS)
    static let spacing: CGFloat = 40
    static let cardSpacing: CGFloat = 40
    static let padding: CGFloat = 60
    #else
    static let spacing: CGFloat = 20
    static let cardSpacing: CGFloat = 16
    static let padding: CGFloat = 24
    #endif
}

/// One logo: its picture on black, with a check when it is chosen.
private struct LogoCard: View {
    let choice: LogoChoice
    let number: Int
    let isChosen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            ZStack {
                Color.black
                if let image = choice.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(choice.aspectRatio, contentMode: .fit)
                        .padding(10)
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(.rect(cornerRadius: 14))
            .overlay(alignment: .topTrailing) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, isChosen ? Color.accentColor : .black.opacity(0.4))
                    .padding(8)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isChosen ? Color.accentColor : .secondary.opacity(0.4), lineWidth: isChosen ? 3 : 1)
            }
        }
        #if os(tvOS)
        .buttonStyle(.card)
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel("Logo \(number)")
        .accessibilityValue(isChosen ? "Checked" : "Not checked")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("logoWatch.logo.\(number)")
    }

    #if os(tvOS)
    static let size = CGSize(width: 360, height: 220)
    #else
    static let size = CGSize(width: 200, height: 124)
    #endif
}

/// The detector found nothing steady on screen.
struct LogoWatchNothingFound: View {
    @Environment(LogoWatchController.self) private var logoWatch

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "viewfinder.trianglebadge.exclamationmark").font(.system(size: 40))
            Text("No Logos Found").font(.title2.bold()).accessibilityIdentifier("logoWatch.nothingFound")
            Text(logoWatch.isManual
                 ? "Nothing in the box stayed in place. Try again while the logo shows, with the box around all of it."
                 : "Nothing stayed in place on screen. Try again while the program shows its logo.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Try Again") { logoWatch.retry() }
                    .accessibilityIdentifier("logoWatch.retry")
                Button("Cancel", role: .cancel) { logoWatch.cancelDetection() }
                    .accessibilityIdentifier("logoWatch.cancel")
            }
        }
        .padding(LogoWatchPicker.padding)
        .frame(maxWidth: 520)
    }
}
