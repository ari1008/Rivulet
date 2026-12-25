// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Account > Live TV: opens the choice of the countries and folders to read. The page holds the sheet: on a section
/// of its form, the first tap is lost.
struct IOSFolderChoiceSection: View {
    @Binding var isChoosing: Bool
    @ObservedObject private var choices = FolderChoiceStore.shared
    @ObservedObject private var store = LiveTVDataStore.shared

    var body: some View {
        Section {
            Button { isChoosing = true } label: {
                LabeledContent("Countries and Folders") {
                    if store.isLoadingChannels { ProgressView() } else { Text(choices.choice.readsAll ? "All" : "Chosen") }
                }
            }
            .tint(.primary)
            .disabled(store.isLoadingChannels || store.sourceFolders.isEmpty)
        } footer: {
            Text("Reads only the channels you choose, so Live TV takes less memory. A match is not offered on the channels left out either.")
        }
    }
}

/// Nothing changes until Apply, as the channels and their guide are then downloaded again.
struct IOSFolderChoiceView: View {
    @State private var choice = FolderChoiceStore.shared.choice
    @ObservedObject private var store = LiveTVDataStore.shared
    @ObservedObject private var locks = FolderLockStore.shared
    @ObservedObject private var adults = AdultLock.shared
    @Environment(\.dismiss) private var dismiss

    /// A folder that is hidden is not named here either.
    private func folders(of source: String) -> [FolderTally] {
        (store.sourceFolders[source] ?? []).filter { !locks.hidden.contains($0.folder) && !adults.shield.hides([$0.folder], isAdult: false) }
    }

    var body: some View {
        let sources = store.sources.filter { store.sourceFolders[$0.id] != nil }
        let folders = sources.flatMap { self.folders(of: $0.id) }
        NavigationStack {
            Form {
                Section {
                    Toggle("Choose What to Read", isOn: $choice.isOn)
                    if choice.isOn {
                        LabeledContent("Channels Read") {
                            Text("\(folders.filter { choice.reads($0.folder) }.reduce(0) { $0 + $1.channels }) of \(folders.reduce(0) { $0 + $1.channels })")
                        }
                    }
                } footer: {
                    Text("Your favorites, the channels in your lists, the ones you just watched and planned recordings always stay. Applying a change, or turning this off, downloads the channels and the guide again. This choice stays on this device.")
                }
                if choice.isOn {
                    Section {
                        ForEach(sources) { source in
                            NavigationLink(source.displayName) {
                                IOSFolderPicker(title: source.displayName, folders: self.folders(of: source.id), choice: $choice)
                            }
                        }
                    } header: {
                        Text("Folders")
                    }
                    Section {
                        ForEach(FolderCountry.all(in: folders)) { country in
                            Toggle(isOn: Binding { choice.countries.contains(country.code) } set: { choice.set($0, country: country.code) }) {
                                Text(verbatim: "\(CountryLineup.flag(of: country.code)) \(CountryLineup.name(of: country.code))")
                                Text("\(country.channels) channels")
                            }
                        }
                    } header: {
                        Text("Countries")
                    } footer: {
                        Text("With no country chosen, all of them are read. A folder of no known country is read until you turn it off.")
                    }
                }
            }
            .navigationTitle("Countries and Folders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply", role: .confirm, action: apply) }
            }
        }
    }

    private func apply() {
        let changes = choice.effective != FolderChoiceStore.shared.choice.effective
        FolderChoiceStore.shared.choice = choice
        if changes { Task { await LiveTVDataStore.shared.readChosenFolders() } }
        dismiss()
    }
}

private struct IOSFolderPicker: View {
    let title: String
    let folders: [FolderTally]
    @Binding var choice: FolderChoice
    @State private var query = ""

    var body: some View {
        List(folders.filter { query.isEmpty || $0.folder.title.localizedStandardContains(query) }, id: \.folder) { tally in
            Toggle(isOn: Binding { choice.reads(tally.folder) } set: { choice.set($0, folder: tally.folder) }) {
                Text(verbatim: tally.folder.title)
                Text("\(tally.channels) channels")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Find a Folder")
    }
}
