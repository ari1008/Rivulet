// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Channels by country: a section to open for each, with one line for each station.
struct IOSCountryChannelsView<Header: View>: View {
    @ObservedObject var model: CountryLineupModel
    let play: (UnifiedChannel) -> Void
    let menu: (UnifiedChannel, UnifiedProgram?) -> [[LiveMenuAction]]
    @ViewBuilder let header: () -> Header
    /// The countries left open, by id, separated by commas. Nil until the viewer has opened or closed one.
    @AppStorage("iosLiveTVOpenCountries") private var savedOpen: String?

    var body: some View {
        Group {
            if let lineup = model.lineup { list(lineup.countries) } else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: model.start)
    }

    private func list(_ countries: [CountryLineup.Country]) -> some View {
        List {
            header()
            ForEach(countries) { country in
                Section(isExpanded: isOpen(country, in: countries)) {
                    ForEach(country.stations) { IOSStationRow(station: $0, play: play, menu: menu) }
                } header: {
                    IOSCountryHeader(country: country)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func isOpen(_ country: CountryLineup.Country, in countries: [CountryLineup.Country]) -> Binding<Bool> {
        // The viewer's own country is open to begin with.
        let open = savedOpen.map { Set($0.split(separator: ",").map(String.init)) } ?? Set(countries.prefix(1).map(\.id))
        return Binding(
            get: { open.contains(country.id) },
            set: { savedOpen = ($0 ? open.union([country.id]) : open.subtracting([country.id])).sorted().joined(separator: ",") }
        )
    }
}

private struct IOSCountryHeader: View {
    let country: CountryLineup.Country

    var body: some View {
        HStack(spacing: 10) {
            if let flag { Text(flag).accessibilityHidden(true) }
            Text(country.code.map { CountryLineup.name(of: $0) } ?? String(localized: "Other Channels"))
            Text(country.stations.count, format: .number).font(.subheadline).foregroundStyle(.secondary)
        }
        .font(.title3.weight(.semibold))
        .textCase(nil)
    }

    /// Two regional indicator letters draw a flag.
    private var flag: String? {
        guard let code = country.code else { return nil }
        let letters = code.uppercased().unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 + $0.value - 65) }
        return String(String.UnicodeScalarView(letters))
    }
}

/// A station with its logo and what it shows now. A tap plays its best copy.
private struct IOSStationRow: View {
    let station: Station
    let play: (UnifiedChannel) -> Void
    let menu: (UnifiedChannel, UnifiedProgram?) -> [[LiveMenuAction]]
    @ObservedObject private var store = LiveTVDataStore.shared

    /// Copies of one station do not all have a guide.
    private var program: UnifiedProgram? { station.copies.lazy.compactMap(store.getCurrentProgram).first }

    var body: some View {
        let program = program
        Button { play(station.channel) } label: {
            HStack(spacing: 14) {
                IOSStationLogo(station: station).frame(width: 76, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(station.name).font(.headline)
                    if let program {
                        Text("\(program.displayTitle) · \(program.timeRange)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .contextMenu { IOSLiveMenuContent(sections: menu(station.channel, program)) }
    }
}

/// A station's logo on the shade it reads best on; its name when no logo loads.
private struct IOSStationLogo: View {
    let station: Station
    @State private var image: UIImage?
    @State private var backdrop = LogoBackdrop.dark

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: backdrop == .light ? 0.92 : 0.16))
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .padding(6)
            } else {
                Text(station.name)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .padding(4)
            }
        }
        .accessibilityHidden(true)
        .task(id: station.logos) { await load() }
    }

    /// The first logo that loads, among the few its copies come with.
    private func load() async {
        (image, backdrop) = (nil, .dark)
        for url in station.logos.prefix(3) {
            if let found = await IOSArtworkCache.shared.image(for: url) {
                if let picture = found.cgImage { backdrop = LogoBackdrop(for: picture) }
                image = found
                return
            }
            if Task.isCancelled { return }
        }
    }
}
