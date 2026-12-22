// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Account > MDBList: the person's API key, for scores and lists of ideas.
struct IOSMDBListView: View {
    private let account = MDBListAccount.shared
    @State private var key = ""
    @State private var isConnecting = false
    @State private var failure: String?
    @State private var confirmingDisconnect = false

    var body: some View {
        Form {
            if account.isConnected {
                Section {
                    LabeledContent("Status", value: String(localized: "Connected"))
                    Button("Disconnect", role: .destructive) {
                        if CloudSync.shared.isSynced(accountID: MDBListAccount.syncID) { confirmingDisconnect = true } else { account.disconnect() }
                    }
                    .confirmationDialog("Disconnect", isPresented: $confirmingDisconnect) {
                        Button("This Device Only") { account.disconnect() }
                        Button("All Devices", role: .destructive) { account.disconnect(scope: .everywhere) }
                    }
                }
            } else {
                Section {
                    IOSFormField("API Key", text: $key, prompt: "Required", kind: .password)
                    Button("Connect", action: connect)
                        .disabled(key.isEmpty || isConnecting)
                } footer: {
                    Text("A free key is at the bottom of mdblist.com's preferences. It brings Rotten Tomatoes and other scores, and your lists as ideas in Requests.")
                }
                Section {
                    Link("Open MDBList Preferences", destination: URL(string: "https://mdblist.com/preferences/")!)
                }
            }
        }
        .navigationTitle(Text(verbatim: "MDBList"))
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
