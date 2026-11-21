//
//  TVFocusOverflow.swift
//  Consolation
//
//  Apple TV: a focused row in a List or Form lifts and grows past the list's sides, and the list's scroll view clipped
//  it, cutting the rounded ends (and the first row's top) off the white pill. Lists and forms let it overhang their
//  sides and keep room above their first row, while rows scrolled past the top or bottom stay clipped as before.
//

import SwiftUI

extension View {
    /// Apple TV: lets a focused row's lift reach `overhang` points past the list's leading and trailing edges. Use it
    /// on every List and Form. Does nothing elsewhere.
    func focusLiftRoom(_ overhang: CGFloat = 60) -> some View {
        #if os(tvOS)
        scrollClipDisabled()
            // The lift grows up and down too: room above the first row and below the last, inside the list, so
            // rows scrolled past its top and bottom are still clipped at its edges.
            .contentMargins(.vertical, 16, for: .scrollContent)
            .mask {
                Rectangle().padding(.horizontal, -overhang)
            }
        #else
        self
        #endif
    }
}
