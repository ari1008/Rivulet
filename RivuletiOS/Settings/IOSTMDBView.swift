// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Account > TMDB: the person's own API key, for Discover and the collections by streaming service.
struct IOSTMDBView: View {
    private let account = TMDBAccount.shared
    @State private var key = ""
    @State private var isConnecting = false
    @State private var failure: String?
    @State private var confirmingDisconnect = false

    var body: some View {
        Form {
            if account.hasKey {
                Section {
                    LabeledContent("Status", value: String(localized: "Connected"))
                    Button("Remove Key", role: .destructive) {
                        if CloudSync.shared.isSynced(accountID: TMDBAccount.syncID) { confirmingDisconnect = true } else { Task { await account.disconnect() } }
                    }
                    .confirmationDialog("Remove Key", isPresented: $confirmingDisconnect) {
                        Button("This Device Only") { Task { await account.disconnect() } }
                        Button("All Devices", role: .destructive) { Task { await account.disconnect(scope: .everywhere) } }
                    }
                }
            } else {
                Section {
                    if TMDBCredential.bundled != nil {
                        LabeledContent("Status", value: String(localized: "Built-In Key"))
                    }
                    IOSFormField("API Key", text: $key, prompt: "Required", kind: .password)
                    Button("Connect", action: connect)
                        .disabled(key.isEmpty || isConnecting)
                } footer: {
                    Text("Discover and the collections by streaming service come from TMDB. A key is free with a TMDB account.")
                }
                Section {
                    Link("Create a Key on TMDB", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
                }
            }
        }
        .navigationTitle(Text(verbatim: "TMDB"))
        .alert("Couldn't Connect", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func connect() {
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                try await account.connect(key)
                key = ""
            } catch { failure = error.localizedDescription }
        }
    }
}
