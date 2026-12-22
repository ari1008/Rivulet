// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Account > Live TV: XMLTV guides that fill channels the sources leave empty.
struct IOSBackupGuidesSection: View {
    @ObservedObject private var list = BackupGuideList.shared
    @ObservedObject private var store = LiveTVDataStore.shared
    @State private var showingAdd = false

    private var suggestions: [BackupGuide] {
        BackupGuide.suggestions.filter { suggestion in !list.guides.contains { $0.id == suggestion.id } }
    }

    var body: some View {
        Section {
            ForEach(list.guides) { guide in
                row(guide)
                    .swipeActions {
                        Button("Remove", role: .destructive) { Task { await store.removeBackupGuide(guide) } }
                    }
            }
            ForEach(suggestions) { guide in
                Button("Add \(guide.name)") { Task { await store.addBackupGuide(guide) } }
            }
            Button("Add Another Guide…") { showingAdd = true }
        } header: {
            Text("Backup Guides")
        } footer: {
            Text("Used only for channels whose own guide is empty. Guides are tried from top to bottom.")
        }
        .sheet(isPresented: $showingAdd) { IOSBackupGuideForm() }
    }

    private func row(_ guide: BackupGuide) -> some View {
        LabeledContent {
            if store.isLoadingEPG {
                ProgressView()
            } else if let issue = store.epgIssues.first(where: { $0.sourceId == guide.id }) {
                Text(issue.reason).foregroundStyle(.red)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(guide.name)
                // The host only: a provider's address can hold a password.
                Text(guide.url.host() ?? "").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct IOSBackupGuideForm: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var name = ""

    private var guide: BackupGuide? {
        guard let url = URL(string: sanitizeURL(address)), let host = url.host(), !host.isEmpty else { return nil }
        let name = name.trimmingCharacters(in: .whitespaces)
        return BackupGuide(name: name.isEmpty ? host : name, url: url)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    IOSFormField("Guide", text: $address, prompt: "https://example.com/guide.xml.gz", kind: .url)
                    IOSFormField("Name", text: $name, prompt: "Optional")
                } footer: {
                    Text("An XMLTV link, compressed or not.")
                }
            }
            .navigationTitle("Add Guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        guard let guide else { return }
                        Task { await LiveTVDataStore.shared.addBackupGuide(guide) }
                        dismiss()
                    }
                    .disabled(guide == nil)
                }
            }
        }
        .presentationSizing(.form)
    }
}
