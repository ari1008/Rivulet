// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Everything Live TV can show: the viewer's channels and lists, then every folder of
/// every source. A star beside a list or folder shows it on the viewer's own page.
struct IOSLiveTVMenu: View {
    @Binding var scope: LiveTVScope
    let catalog: ChannelCatalog
    let openSport: () -> Void
    let openRecordings: () -> Void
    @ObservedObject private var store = ChannelListStore.shared
    @ObservedObject private var locks = FolderLockStore.shared
    @ObservedObject private var adults = AdultLock.shared
    @State private var query = ""
    @State private var collapsedSources: Set<String> = []
    @State private var naming: IOSListNaming?
    @State private var editedList: ChannelList?
    @State private var listToDelete: ChannelList?
    @State private var codeRequest: IOSFolderCodeRequest?
    @State private var adultRequest: IOSAdultCodeRequest?

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        List {
            searchField
            if !isSearching {
                pages
                myLists
                if !locks.folders.isEmpty { lockedFolders }
                if adults.locksSomething { Section("Adult Content") { IOSAdultLockButtons(request: $adultRequest) } }
            }
            ForEach(catalog.sources(matching: query)) { source in
                Section(isExpanded: isExpanded(source)) {
                    ForEach(source.folders) { folderRow($0) }
                } header: {
                    Text(source.name)
                }
            }
        }
        .listStyle(.sidebar)
        .listNaming($naming)
        .sheet(item: $codeRequest) { IOSFolderCodeSheet(request: $0) { scope = .folder($0) } }
        .adultCodeSheet($adultRequest)
        .sheet(item: $editedList) { IOSChannelListEditor(listId: $0.id, catalog: catalog) }
        .confirmationDialog("Delete this list?", isPresented: .init(get: { listToDelete != nil }, set: { if !$0 { listToDelete = nil } }),
                            titleVisibility: .visible, presenting: listToDelete) { list in
            Button("Delete “\(list.name)”", role: .destructive) { store.delete(list.id) }
        }
    }

    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Find a Folder", text: $query)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
            }
        }
    }

    // MARK: Pages

    private var pages: some View {
        Section {
            row("My Channels", systemImage: "star", opens: .mine)
            row("What's On", systemImage: "sparkles.tv", opens: .whatsOn)
            row("By Country", systemImage: "globe.europe.africa", opens: .countries)
            row("All Channels", systemImage: "tv", opens: .allChannels, count: catalog.channels.count)
            Button(action: openSport) { Label("Sport", systemImage: "sportscourt") }
            Button(action: openRecordings) { Label("Recordings", systemImage: "recordingtape") }
        }
    }

    // MARK: Lists

    private var myLists: some View {
        Section("My Lists") {
            ForEach(store.lists) { list in
                row("\(list.name)", systemImage: "list.star", opens: .list(id: list.id),
                    count: catalog.channels(withIds: list.channelIds).count, pin: .list(id: list.id))
                    .contextMenu { listMenu(list) }
            }
            Button { naming = .new() } label: { Label("New List…", systemImage: "plus") }
        }
    }

    @ViewBuilder
    private func listMenu(_ list: ChannelList) -> some View {
        Button { editedList = list } label: { Label("Edit Channels…", systemImage: "pencil") }
        Button { naming = .rename(list) } label: { Label("Rename…", systemImage: "character.cursor.ibeam") }
        pinMenu(.list(id: list.id))
        Divider()
        Button(role: .destructive) { listToDelete = list } label: { Label("Delete List", systemImage: "trash") }
    }

    // MARK: Locked folders

    /// Shut, the folders are here by name only. Open, they are back among the others, and this offers to shut them.
    private var lockedFolders: some View {
        Section("Locked Folders") {
            if locks.hidden.isEmpty {
                Button { locks.lockAgain() } label: { Label("Lock Now", systemImage: "lock") }
                Button { codeRequest = .change } label: { Label("Change Code…", systemImage: "key") }
            } else {
                ForEach(locks.hidden.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { folder in
                    Button { codeRequest = .open(folder) } label: { Label(folder.title, systemImage: "lock.fill").lineLimit(1) }
                }
            }
        }
    }

    @ViewBuilder
    private func lockMenu(_ folder: ChannelFolder) -> some View {
        if locks.folders.contains(folder) {
            Button { locks.removeLock(from: folder) } label: { Label("Remove Lock", systemImage: "lock.slash") }
        } else {
            Button { if locks.needsCode { codeRequest = .create(folder) } else { locks.lock(folder) } } label: {
                Label("Lock with a Code", systemImage: "lock")
            }
        }
    }

    // MARK: Folders

    private func folderRow(_ folder: ChannelFolder) -> some View {
        row("\(folder.title)", systemImage: locks.folders.contains(folder) ? "lock.open" : "folder", opens: .folder(folder),
            count: catalog.channels(in: folder).count, pin: .folder(folder))
            .contextMenu {
                pinMenu(.folder(folder))
                Divider()
                lockMenu(folder)
            }
    }

    /// A search shows its matches whether or not the source was folded away.
    private func isExpanded(_ source: ChannelCatalog.Source) -> Binding<Bool> {
        Binding(
            get: { isSearching || !collapsedSources.contains(source.id) },
            set: { if $0 { collapsedSources.remove(source.id) } else { collapsedSources.insert(source.id) } }
        )
    }

    // MARK: Shared

    private func row(_ title: LocalizedStringKey, systemImage: String, opens page: LiveTVScope,
                     count: Int? = nil, pin: PinnedCollection? = nil) -> some View {
        let isOpen = scope == page
        return HStack {
            Button { scope = page } label: {
                HStack {
                    Label(title, systemImage: systemImage).lineLimit(1)
                    Spacer(minLength: 4)
                    if let count { Text(count, format: .number).font(.footnote).foregroundStyle(.secondary) }
                }
                .contentShape(.rect)
            }
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            if let pin { pinButton(pin) }
        }
        .buttonStyle(.borderless)
        .foregroundStyle(isOpen ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        .fontWeight(isOpen ? .semibold : nil)
        .listRowBackground(isOpen ? Rectangle().fill(.tint.opacity(0.15)) : nil)
    }

    private func pinButton(_ pin: PinnedCollection) -> some View {
        let isPinned = store.isPinned(pin)
        return Button { store.togglePin(pin) } label: {
            Image(systemName: isPinned ? "star.fill" : "star")
                .foregroundStyle(isPinned ? AnyShapeStyle(.yellow) : AnyShapeStyle(.gray))
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
        .accessibilityLabel(isPinned ? "Remove from My Channels" : "Show in My Channels")
    }

    @ViewBuilder
    private func pinMenu(_ pin: PinnedCollection) -> some View {
        if store.isPinned(pin) {
            Button { store.movePin(pin, up: true) } label: { Label("Move Up", systemImage: "arrow.up") }
                .disabled(store.pins.first == pin)
            Button { store.movePin(pin, up: false) } label: { Label("Move Down", systemImage: "arrow.down") }
                .disabled(store.pins.last == pin)
            Button { store.togglePin(pin) } label: { Label("Remove from My Channels", systemImage: "star.slash") }
        } else {
            Button { store.togglePin(pin) } label: { Label("Show in My Channels", systemImage: "star") }
        }
    }
}
