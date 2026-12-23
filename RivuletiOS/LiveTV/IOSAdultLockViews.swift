// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Opens and shuts the adult lock: the same buttons in the Live TV menu, on the IPTV page and in the settings.
struct IOSAdultLockButtons: View {
    @Binding var request: IOSAdultCodeRequest?
    @ObservedObject private var lock = AdultLock.shared

    var body: some View {
        if lock.isOpen {
            Button { lock.lockAgain() } label: { Label("Lock Now", systemImage: "lock") }
            Button { request = .change } label: { Label("Change Code…", systemImage: "key") }
        } else if lock.needsCode {
            Button { request = .create } label: { Label("Create a Code…", systemImage: "key") }
        } else {
            Button { request = .open } label: { Label("Show Adult Content…", systemImage: "lock.fill") }
        }
    }
}

enum IOSAdultCodeRequest: Identifiable {
    case create, open, change
    var id: Self { self }
}

extension View {
    func adultCodeSheet(_ request: Binding<IOSAdultCodeRequest?>) -> some View {
        sheet(item: request) { IOSAdultCodeSheet(request: $0) }
    }
}

private struct IOSAdultCodeSheet: View {
    let request: IOSAdultCodeRequest

    var body: some View {
        let lock = AdultLock.shared
        switch request {
        case .open: IOSCodeSheet(title: String(localized: "Adult Content")) { lock.open(with: $0).problem }
        case .create: IOSCodeSheet(title: String(localized: "Create a Code"), newCodeNote: note) { lock.create(code: $0) ? nil : .notSaved }
        case .change: IOSCodeSheet(title: String(localized: "Change Code"), newCodeNote: note) { lock.changeCode(to: $0) ? nil : .notSaved }
        }
    }

    private var note: String {
        String(localized: "4 to 8 digits. The code shows adult channels, movies and shows until you leave the app. If you forget it, remove your IPTV sources and add them again.")
    }
}

/// Account > Live TV > Adult Content: the lock, and every folder with what it was taken for.
struct IOSAdultContentView: View {
    private struct Place: Identifiable {
        let id: String
        let name: String
        let folders: [ChannelFolder]
    }

    @ObservedObject private var lock = AdultLock.shared
    @ObservedObject private var store = LiveTVDataStore.shared
    @ObservedObject private var iptv = IPTVLibraries.shared
    @State private var request: IOSAdultCodeRequest?
    @State private var places: [Place] = []
    @State private var query = ""

    var body: some View {
        Form {
            Section {
                if lock.locksSomething { IOSAdultLockButtons(request: $request) } else { Text("None Found").foregroundStyle(.secondary) }
            } footer: {
                Text("Keeps pornographic channels, movies and shows out of every page and out of Search until you type the code. Other titles stay visible, whatever their age rating.")
            }
            ForEach(places) { place in
                let folders = place.folders.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
                if !folders.isEmpty {
                    Section(place.name) { ForEach(folders) { row($0) } }
                }
            }
        }
        .navigationTitle("Adult Content")
        .searchable(text: $query, prompt: "Find a Folder")
        .adultCodeSheet($request)
        .task(id: PlacesKey(shield: lock.shield, channels: store.channels.count, libraries: iptv.libraries.count)) { places = await readPlaces() }
    }

    private struct PlacesKey: Equatable {
        let shield: AdultShield
        let channels: Int
        let libraries: Int
    }

    /// A folder that is hidden is not named here either.
    private func row(_ folder: ChannelFolder) -> some View {
        Picker(selection: Binding(get: { lock.choice(for: folder) }, set: { lock.choose($0, for: folder) })) {
            Text("Automatic").tag(AdultLock.Choice.automatic)
            Text("Adult").tag(AdultLock.Choice.adult)
            if lock.isOpen || lock.choice(for: folder) == .notAdult { Text("Not Adult").tag(AdultLock.Choice.notAdult) }
        } label: {
            Label { Text(verbatim: folder.title) } icon: { Image(systemName: lock.isAdult(folder) ? "lock.open" : "folder") }
        }
        .pickerStyle(.menu)
    }

    private func readPlaces() async -> [Place] {
        let names = Dictionary(store.sources.filter { !$0.sourceType.followsServer }.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        var channels: [String: [ChannelFolder]] = [:]
        var seen = Set<ChannelFolder>()
        for folder in store.channels.lazy.compactMap(\.folder) where names[folder.sourceId] != nil && seen.insert(folder).inserted {
            channels[folder.sourceId, default: []].append(folder)
        }
        var places = channels.map { Place(id: $0, name: names[$0] ?? "", folders: $1) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for provider in iptv.providers {
            let folders = await provider.visibleFolders()
            places.append(Place(id: provider.id, name: String(localized: "\(provider.displayName), Movies & Shows"), folders: folders))
        }
        return places
    }
}
