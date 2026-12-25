// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Every channel of a page, one line each. A `List`, as a page can hold a whole lineup.
struct IOSChannelListView: View {
    let page: LiveTVPageModel.Page
    let actions: IOSLiveActions
    /// The channel shown beside the list; nil where a tap plays.
    var selection: Binding<UnifiedChannel?>?

    var body: some View {
        List {
            ForEach(page.sections) { section in
                Section {
                    ForEach(section.stations) { row($0) }
                } header: {
                    // One section needs no name: the chip above gives it.
                    if page.sections.count > 1, let title = section.title {
                        Text(verbatim: title).font(.headline).foregroundStyle(AppTheme.text).textCase(nil)
                    }
                }
                .listSectionSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        // Another page starts from its top.
        .id(page.scope)
    }

    private func row(_ station: Station) -> some View {
        IOSChannelRow(station: station, style: style(of: station), actions: actions) { _ in
            if let selection { selection.wrappedValue = station.channel } else { actions.play(station.channel) }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 2, leading: selection == nil ? IOSShelfGeometry.leading : 8,
                                  bottom: 2, trailing: selection == nil ? IOSShelfGeometry.leading : 8))
    }

    private func style(of station: Station) -> IOSChannelRow.Style {
        guard let selection else { return .compact }
        return .column(isSelected: selection.wrappedValue?.id == station.channel.id)
    }
}
