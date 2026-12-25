// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Account > Seerr. Signed out: the address, then the account to use. Signed in: the server, the user and Sign Out.
struct IOSSeerrAccountView: View {
    private let session = SeerrSession.shared
    @State private var address = ""
    @State private var method = SeerrSession.SignInMethod.mediaServer
    @State private var user = ""
    @State private var secret = ""
    @State private var isSigningIn = false
    @State private var failure: String?
    @State private var confirmingSignOut = false

    /// The home's server, for anyone but the first person: they only have an account of their own to give.
    private var homeServer: URL? { ViewerStore.shared.isManager ? nil : session.homeServer }

    var body: some View {
        Form {
            if let account = session.account {
                Section {
                    LabeledContent("Server", value: account.serverName)
                    LabeledContent("User", value: account.userName)
                } footer: {
                    Text("Requests is in the sidebar on iPad, and in Library on iPhone.")
                }
                let synced = ViewerStore.shared.isManager && CloudSync.shared.isSynced(accountID: SeerrSession.syncID)
                Section {
                    Button("Sign Out", role: .destructive) { confirmingSignOut = true }
                        .confirmationDialog("Sign out of Seerr?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
                            if synced {
                                Button("This Device Only") { session.signOut() }
                                Button("All Devices", role: .destructive) { session.signOut(scope: .everywhere) }
                            } else {
                                Button("Sign Out", role: .destructive) { session.signOut() }
                            }
                        } message: {
                            if synced {
                                Text("Your \("Seerr") sign-in is shared through iCloud. Sign out of this device only, or of every device?")
                            } else {
                                Text("You can sign back in at any time.")
                            }
                        }
                }
            } else {
                signInSections
            }
        }
        .navigationTitle("Seerr")
        .onAppear { if address.isEmpty, let home = homeServer { address = home.absoluteString } }
        .disabled(isSigningIn)
        .alert("Couldn't Sign In", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    @ViewBuilder private var signInSections: some View {
        if homeServer == nil {
            Section {
                IOSFormField("Address", text: $address, prompt: "Required", kind: .url)
            } header: {
                Text("Server")
            } footer: {
                Text("Your Seerr server's address, with its port. Overseerr and Jellyseerr work too.")
            }
        }
        Section {
            Picker("Sign In With", selection: $method) {
                Text("Emby or Jellyfin Account").tag(SeerrSession.SignInMethod.mediaServer)
                Text("Seerr Account").tag(SeerrSession.SignInMethod.seerr)
                if homeServer == nil { Text("API Key").tag(SeerrSession.SignInMethod.apiKey) }
            }
            switch method {
            case .mediaServer:
                IOSFormField("Username", text: $user, prompt: "Required", kind: .username)
                IOSFormField("Password", text: $secret, prompt: "None", kind: .password)
            case .seerr:
                IOSFormField("Email", text: $user, prompt: "Required", kind: .username)
                IOSFormField("Password", text: $secret, prompt: "Required", kind: .password)
            case .apiKey:
                IOSFormField("API Key", text: $secret, prompt: "Required", kind: .password)
            }
        } footer: {
            if method == .apiKey {
                Text("In Seerr, open Settings > General. The key acts as the server's owner.")
            } else if homeServer != nil {
                Text("Sign in with your own account, so your requests are in your name.")
            }
        }
        .onChange(of: method) { secret = "" }
        Section {
            Button(action: signIn) {
                HStack(spacing: 8) {
                    if isSigningIn {
                        ProgressView()
                        Text("Signing In…")
                    } else {
                        Text("Sign In")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .disabled(address.isEmpty || (method == .apiKey ? secret.isEmpty : user.isEmpty))
        }
    }

    private func signIn() {
        isSigningIn = true
        Task {
            defer { isSigningIn = false }
            do {
                try await session.signIn(address: address, method: method,
                                         user: user.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret)
                secret = ""
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
