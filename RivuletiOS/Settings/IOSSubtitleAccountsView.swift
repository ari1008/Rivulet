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
            ForEach(SubtitleSourceKind.allCases.filter(\.isOffered)) { IOSSubtitleServiceSection(kind: $0) }
        }
        .navigationTitle("Subtitles")
    }
}

private struct IOSSubtitleServiceSection: View {
    let kind: SubtitleSourceKind
    private let accounts = SubtitleAccounts.shared
    @State private var name = ""
    @State private var secret = ""
    @State private var isConnecting = false
    @State private var failure: String?

    var body: some View {
        Section {
            if kind.signIn == .none {
                LabeledContent("Status", value: String(localized: "Always On"))
            } else if let login = accounts.logins[kind] {
                LabeledContent("Status", value: login.name.isEmpty ? String(localized: "Connected") : login.name)
                Button("Disconnect", role: .destructive) { accounts.disconnect(kind) }
            } else {
                if kind.signIn == .nameAndPassword {
                    IOSFormField("Username", text: $name, prompt: "Required", kind: .username)
                    IOSFormField("Password", text: $secret, prompt: "Required", kind: .password)
                } else {
                    IOSFormField("API Key", text: $secret, prompt: "Required", kind: .password)
                }
                Button("Connect", action: connect)
                    .disabled(secret.isEmpty || kind.signIn == .nameAndPassword && name.isEmpty || isConnecting)
                if let page = kind.accountPage {
                    Link(kind.signIn == .key ? "Get a Free Key" : "Create a Free Account", destination: page)
                }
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

    private var explanation: LocalizedStringKey {
        switch kind {
        case .subvault: "TV episodes, with no account."
        case .subdl: "Movies and shows. Create an account, then copy the key from its API page."
        case .subSource: "Movies and shows. Create an account, then copy the key from the API tab of its dashboard."
        case .openSubtitles: "Movies and shows, matched to the exact file. A free account downloads 20 subtitles a day."
        }
    }

    private func connect() {
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                try await accounts.connect(kind, name: name, secret: secret)
                (name, secret) = ("", "")
            } catch SubtitleSourceError.wrongAccount {
                failure = String(localized: "The service refused this account. Check what you typed.")
            } catch { failure = error.localizedDescription }
        }
    }
}
