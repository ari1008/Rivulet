// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// What the name prompt is for.
enum IOSListNaming {
    /// A new list, holding `channel` from the start.
    case new(channel: UnifiedChannel? = nil)
    case rename(ChannelList)
}

extension View {
    /// Asks for a list's name, then creates or renames the list.
    func listNaming(_ naming: Binding<IOSListNaming?>) -> some View {
        modifier(IOSListNamingAlert(naming: naming))
    }
}

private struct IOSListNamingAlert: ViewModifier {
    @Binding var naming: IOSListNaming?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: naming != nil) {
                if case .rename(let list) = naming { name = list.name } else if naming != nil { name = "" }
            }
            .alert(title, isPresented: .init(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { naming in
                TextField("Sport", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") { save(naming) }
            }
    }

    private var title: LocalizedStringKey {
        if case .rename = naming { "Rename List" } else { "New List" }
    }

    private func save(_ naming: IOSListNaming) {
        switch naming {
        case .new(let channel): ChannelListStore.shared.create(named: name, with: channel.map { [$0.id] } ?? [])
        case .rename(let list): ChannelListStore.shared.rename(list.id, to: name)
        }
    }
}

/// Which of the viewer's lists hold a channel, and a way to start a new one with it.
struct IOSAddToListSheet: View {
    let channel: UnifiedChannel
    @ObservedObject private var store = ChannelListStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var naming: IOSListNaming?

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.lists) { list in
                    IOSListMembershipRow(title: list.name, isMember: list.channelIds.contains(channel.id)) {
                        store.toggle(channel.id, in: list.id)
                    }
                }
                Button { naming = .new(channel: channel) } label: { Label("New List…", systemImage: "plus") }
            }
            .navigationTitle(channel.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .listNaming($naming)
        }
        .presentationDetents([.medium, .large])
    }
}

/// A list's channels: reorder, remove, and search the whole lineup to add more.
struct IOSChannelListEditor: View {
    let listId: String
    let catalog: ChannelCatalog
    @ObservedObject private var store = ChannelListStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private static let resultLimit = 200

    private var list: ChannelList? { store.list(listId) }
    private var channels: [UnifiedChannel] { catalog.channels(withIds: list?.channelIds ?? []) }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty { members } else { results }
            }
            .navigationTitle(list?.name ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Add Channels")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .overlay {
                if query.isEmpty, channels.isEmpty {
                    ContentUnavailableView("No Channels", systemImage: "list.bullet", description: Text("Search above to add channels."))
                }
            }
        }
    }

    private var members: some View {
        ForEach(channels) { Text($0.name) }
            .onMove { store.moveChannels(in: listId, shown: Set(channels.map(\.id)), fromOffsets: $0, toOffset: $1) }
            .onDelete { offsets in
                let removed = offsets.map { channels[$0].id }
                removed.forEach { store.toggle($0, in: listId) }
            }
            .environment(\.editMode, .constant(.active))
    }

    private var results: some View {
        let members = Set(list?.channelIds ?? [])
        let matches = catalog.channels.lazy.filter { $0.name.localizedStandardContains(query) }.prefix(Self.resultLimit)
        return ForEach(Array(matches)) { channel in
            IOSListMembershipRow(title: channel.name, subtitle: channel.groupTitle, isMember: members.contains(channel.id)) {
                store.toggle(channel.id, in: listId)
            }
        }
    }
}

private struct IOSListMembershipRow: View {
    let title: String
    var subtitle: String?
    let isMember: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack {
                VStack(alignment: .leading) {
                    Text(title)
                    if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer()
                Image(systemName: isMember ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isMember ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isMember ? .isSelected : [])
    }
}
