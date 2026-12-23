// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Account > Subtitles: the person's own accounts on the services subtitles are searched on.
struct IOSSubtitleAccountsView: View {
    var body: some View {
        Form {
            Section {} footer: {
                Text("The player searches every connected service at once. More services means more subtitles.")
            }
            ForEach(SubtitleSourceKind.allCases) { IOSSubtitleServiceSection(kind: $0) }
        }
        .navigationTitle("Subtitles")
    }
}

private struct IOSSubtitleServiceSection: View {
    let kind: SubtitleSourceKind
    private let accounts = SubtitleAccounts.shared
    @State private var key = ""
    @State private var name = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var failure: String?
    @State private var confirmingDisconnect = false

    var body: some View {
        Section {
            if kind.signIn == .none {
                LabeledContent("Status", value: String(localized: "Always On"))
            } else if let login = accounts.logins[kind] {
                LabeledContent("Status", value: login.name.isEmpty ? String(localized: "Connected") : login.name)
                Button("Disconnect", role: .destructive) {
                    if CloudSync.shared.isSynced(accountID: kind.syncID) { confirmingDisconnect = true } else { accounts.disconnect(kind) }
                }
                .confirmationDialog("Disconnect", isPresented: $confirmingDisconnect) {
                    Button("This Device Only") { accounts.disconnect(kind) }
                    Button("All Devices", role: .destructive) { accounts.disconnect(kind, scope: .everywhere) }
                }
            } else {
                if kind.signIn == .keyAndPassword {
                    IOSFormField("Username", text: $name, prompt: "Required", kind: .username)
                    IOSFormField("Password", text: $password, prompt: "Required", kind: .password)
                }
                IOSFormField("API Key", text: $key, prompt: "Required", kind: .password)
                Button("Connect", action: connect)
                    .disabled(!isFilled || isConnecting)
                if let page = kind.keyPage { Link("Get a Free Key", destination: page) }
            }
        } header: {
            Text(verbatim: kind.name)
        } footer: {
            Text(explanation)
        }
        .alert("Couldn't Connect", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var isFilled: Bool {
        !key.isEmpty && (kind.signIn == .key || !name.isEmpty && !password.isEmpty)
    }

    private var explanation: LocalizedStringKey {
        switch kind {
        case .subvault: "TV episodes, with no account."
        case .subdl: "Movies and shows. Create an account, then copy the key from its API page."
        case .subSource: "Movies and shows. Create an account, then copy the key from the API tab of its dashboard."
        case .openSubtitles: "Movies and shows, matched to the exact file. Create an account on opensubtitles.com, then a key on its API page. A free account downloads 20 subtitles a day."
        }
    }

    private func connect() {
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                try await accounts.connect(kind, key: key, name: name, password: password)
                (key, name, password) = ("", "", "")
            } catch SubtitleSourceError.wrongAccount {
                failure = String(localized: "The service refused this account. Check what you typed.")
            } catch { failure = error.localizedDescription }
        }
    }
}
