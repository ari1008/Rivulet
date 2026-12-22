// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Who shares the app, and who is using it now.
struct IOSViewersView: View {
    @ObservedObject private var store = ViewerStore.shared
    @State private var isAdding = false
    @State private var renamed: Viewer?
    @State private var deleted: Viewer?
    @State private var name = ""

    var body: some View {
        List {
            Section {
                ForEach(store.viewers) { row($0) }
                Button("Add a Person", systemImage: "plus") {
                    name = ""
                    isAdding = true
                }
            } footer: {
                Text("Each person has their own teams, favorite channels, channel lists, hidden scores and tracking accounts. What you have watched depends on the user or profile of your Plex, Jellyfin or Emby server.")
            }
        }
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: store.activeID)
        .alert("Add a Person", isPresented: $isAdding) {
            TextField("Name", text: $name)
            Button("Add") { if let viewer = store.add(name) { store.use(viewer.id) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: Binding(get: { renamed != nil }, set: { if !$0 { renamed = nil } }), presenting: renamed) { viewer in
            TextField("Name", text: $name)
            Button("Save") { store.rename(viewer.id, to: name) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete this person?", isPresented: Binding(get: { deleted != nil }, set: { if !$0 { deleted = nil } }), presenting: deleted) { viewer in
            Button("Delete", role: .destructive) { store.delete(viewer) }
            Button("Cancel", role: .cancel) {}
        } message: { viewer in
            Text("The teams, favorites, lists and tracking accounts of \(viewer.name) will be removed.")
        }
    }

    private func row(_ viewer: Viewer) -> some View {
        let isActive = viewer.id == store.activeID
        return Button { store.use(viewer.id) } label: {
            HStack(spacing: 12) {
                IOSViewerBadge(viewer: viewer)
                Text(verbatim: viewer.name).foregroundStyle(Color.primary)
                Spacer()
                if isActive { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
        }
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .swipeActions { actions(viewer) }
        .contextMenu { actions(viewer) }
    }

    @ViewBuilder
    private func actions(_ viewer: Viewer) -> some View {
        if !viewer.isFirst {
            Button("Delete", systemImage: "trash", role: .destructive) { deleted = viewer }
        }
        Button("Rename", systemImage: "pencil") {
            name = viewer.name
            renamed = viewer
        }
    }
}

/// A person's initial, in a color of their own.
struct IOSViewerBadge: View {
    let viewer: Viewer
    private static let colors: [Color] = [.blue, .orange, .green, .pink, .purple, .teal, .red, .indigo]

    /// The same on every device and at every launch, which `hashValue` is not.
    private var color: Color {
        Self.colors[viewer.isFirst ? 0 : Int(viewer.id.utf8.reduce(0) { ($0 &* 31) &+ UInt32($1) } % UInt32(Self.colors.count))]
    }

    var body: some View {
        Text(verbatim: viewer.name.prefix(1).uppercased())
            .font(.headline)
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(color.gradient, in: .circle)
            .accessibilityHidden(true)
    }
}
