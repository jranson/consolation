//
//  SidebarLibrarySettingsRows.swift
//  Consolation
//
//  Under each library server in Settings › Library Servers: Show in Sidebar (off by default), and while it's on, the
//  sidebar icon: the symbol for its kind of server, or one letter or digit.
//

import MediaSourceKit
import SwiftUI

struct SidebarLibrarySettingsRows: View {
    let source: SourceID
    @Environment(PillSettings.self) private var pill

    var body: some View {
        let options = pill.options(for: source)
        Toggle("Show in Sidebar", isOn: Binding(get: { options.isShown }, set: { pill.setShown(source, $0) }))
            .accessibilityIdentifier("settings.sidebarLibrary.\(source.raw)")
        if options.isShown {
            Picker("Sidebar Icon", selection: Binding(get: { options.validMark ?? "" },
                                                      set: { pill.setMark(source, $0.isEmpty ? nil : $0) })) {
                Label("Automatic", systemImage: SidebarLibrary.kindSymbol(for: source)).tag("")
                ForEach(SidebarLibraryOptions.marks, id: \.self) { mark in
                    Label(mark, systemImage: "\(mark.lowercased()).square").tag(mark)
                }
            }
        }
    }
}
