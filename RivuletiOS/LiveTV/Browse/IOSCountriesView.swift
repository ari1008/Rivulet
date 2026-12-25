// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Every country of the lineup, each leading to its channels.
struct IOSCountriesView: View {
    let countries: [CountryLineup.Country]
    let open: (LiveTVScope) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 8) {
                ForEach(countries) { country in
                    Button { open(.country(id: country.id)) } label: { row(country) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, IOSShelfGeometry.leading)
            .padding(.vertical, 8)
        }
    }

    private func row(_ country: CountryLineup.Country) -> some View {
        HStack(spacing: 14) {
            Text(verbatim: country.flag ?? "🌐").font(.title).accessibilityHidden(true)
            Text(verbatim: country.title).font(.headline).foregroundStyle(AppTheme.text)
            Spacer(minLength: 0)
            Text(country.stations.count, format: .number).font(.subheadline).foregroundStyle(AppTheme.secondaryText)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(AppTheme.secondaryText).accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 60)
        .background(AppTheme.surface, in: .rect(cornerRadius: 14))
        .contentShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}
