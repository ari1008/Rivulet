// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Account > Live TV: the guides that fill what the sources leave empty, free ones and the user's.
struct IOSBackupGuidesSection: View {
    @ObservedObject private var list = BackupGuideList.shared
    @ObservedObject private var store = LiveTVDataStore.shared

    @AppStorage(FreeGuides.enabledKey) private var readsFreeGuides = true
    @AppStorage(FreeGuides.comeFirstKey) private var freeGuidesFirst = false

    var body: some View {
        Section {
            Toggle("Free Guides", isOn: $readsFreeGuides)
                .onChange(of: readsFreeGuides) { reload() }
            if readsFreeGuides {
                Toggle("Prefer Free Guides", isOn: $freeGuidesFirst)
                    .onChange(of: freeGuidesFirst) { reload() }
            }
        } footer: {
            Text("Fill what your provider's guide is missing. French, British, American, Spanish and Portuguese channels come first; another country's guide is fetched when you look at its channels. Prefer them if your provider's guide is wrong. They come from xmltvfr.fr and epgshare01.online.")
        }

        Section {
            ForEach(list.guides) { guide in
                row(guide)
                    .swipeActions {
                        Button("Remove", role: .destructive) { Task { await store.removeBackupGuide(guide) } }
                    }
            }
            // A page, not a sheet: one presented from a section closed at once, and took the Account sheet with it.
            NavigationLink("Add Another Guide…") { IOSBackupGuideForm() }
        } header: {
            Text("Backup Guides")
        } footer: {
            Text("Your own guides, read before the free ones to fill what a channel is missing. Guides are tried from top to bottom.")
        }
    }

    private func reload() { Task { await store.reloadBackupGuides() } }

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
}
