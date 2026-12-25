// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Account > Manage, for the administrator of the Emby server: who is watching, the requests to answer, the users.
struct IOSManageView: View {
    @State private var manager: HomeManager?
    @State private var isAdding = false
    @State private var failure: String?
    /// The request being answered, so it is answered once.
    @State private var answering: Int?

    var body: some View {
        // Someone else can come back to the app with this page still open.
        if HomeManager.isOffered {
            Form {
                if let manager, manager.hasLoaded { sections(manager) }
            }
            .overlay { if manager?.hasLoaded != true { ProgressView() } }
            .navigationTitle("Manage")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await manager?.load() }
            .task {
                if manager == nil { manager = HomeManager() }
                await manager?.load()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(15))
                    await manager?.refreshSessions()
                }
            }
            .sheet(isPresented: $isAdding) { if let manager { IOSNewUserSheet(manager: manager) } }
            .alert("Couldn't Answer", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
        }
    }

    @ViewBuilder private func sections(_ manager: HomeManager) -> some View {
        if let failure = manager.failure {
            Section { Label { Text(verbatim: failure) } icon: { Image(systemName: "exclamationmark.triangle") } }
        }
        Section("Watching Now") {
            if manager.sessions.isEmpty { Text("Nobody is watching.").foregroundStyle(.secondary) }
            ForEach(manager.sessions) { IOSManagedSessionRow(session: $0) }
        }
        if manager.answersRequests {
            Section("Requests") {
                if manager.pending.isEmpty { Text("Nothing is waiting for an answer.").foregroundStyle(.secondary) }
                ForEach(manager.pending) { pending in
                    IOSPendingRequestRow(pending: pending) { answer(pending, accept: $0) }
                        .disabled(answering != nil)
                }
            }
        } else {
            Section { } footer: {
                Text("To answer requests here, sign in to Seerr with an account that manages requests.")
            }
        }
        Section {
            ForEach(manager.users) { user in
                NavigationLink { IOSManagedUserPage(manager: manager, id: user.id) } label: {
                    LabeledContent {
                        if user.isAdministrator { Text("Administrator") } else if user.isDisabled { Text("Can't Sign In") }
                    } label: {
                        Text(verbatim: user.name)
                    }
                }
            }
            Button("Add User", systemImage: "plus") { isAdding = true }
        } header: {
            Text("Users of \(manager.serverName)")
        }
    }

    private func answer(_ pending: HomeManager.Pending, accept: Bool) {
        answering = pending.id
        Task {
            defer { answering = nil }
            do { try await manager?.answer(pending, accept: accept) } catch { failure = error.localizedDescription }
        }
    }
}

private struct IOSManagedSessionRow: View {
    let session: ManagedSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: session.userName).font(.headline)
                Spacer()
                if session.isPaused { Image(systemName: "pause.fill").foregroundStyle(.secondary).accessibilityLabel("Paused") }
            }
            Text(verbatim: session.title)
            Text(verbatim: session.device).font(.footnote).foregroundStyle(.secondary)
            if let progress = session.progress { ProgressView(value: progress) }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct IOSPendingRequestRow: View {
    let pending: HomeManager.Pending
    let answer: (Bool) -> Void

    var body: some View {
        HStack(spacing: 14) {
            IOSPlexImage(url: pending.title.posterURL)
                .frame(width: 54, height: 81)
                .clipShape(.rect(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: pending.title.title).font(.headline)
                if let name = pending.request.requestedBy?.displayName {
                    Text("Requested by \(name)").font(.subheadline).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Accept") { answer(true) }.buttonStyle(.appProminent)
                    Button("Decline", role: .destructive) { answer(false) }.buttonStyle(.bordered)
                }
                .controlSize(.small)
            }
        }
    }
}

/// What one user of the server may do. The server applies it, in every app.
private struct IOSManagedUserPage: View {
    let manager: HomeManager
    let id: String
    @State private var isSaving = false
    @State private var failure: String?

    private var user: ManagedUser? { manager.users.first { $0.id == id } }

    var body: some View {
        Form {
            if let user {
                if let seen = user.lastActivity {
                    LabeledContent("Last Seen") { Text(seen, format: .relative(presentation: .named)) }
                }
                if manager.canLimit(user) {
                    limits(user)
                } else {
                    Section { } footer: { Text("An administrator has no limits. Change that on the server itself.") }
                }
            }
        }
        .disabled(isSaving)
        .navigationTitle(user?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't Save", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    @ViewBuilder private func limits(_ user: ManagedUser) -> some View {
        Section {
            Toggle("Can Sign In", isOn: Binding(get: { !user.isDisabled }, set: { isOn in save { try await manager.setDisabled(!isOn, for: user) } }))
        }
        Section {
            Picker("Screens at Once", selection: Binding(get: { user.streamLimit }, set: { limit in save { try await manager.setStreamLimit(limit, for: user) } })) {
                Text("No Limit").tag(Int?.none)
                ForEach(ManagedUser.streamLimits(with: user.streamLimit), id: \.self) { Text($0, format: .number).tag(Int?.some($0)) }
            }
            ForEach(ManagedUser.Permission.allCases) { permission in
                Toggle(permission.title, isOn: Binding(
                    get: { user.allows(permission) },
                    set: { isOn in save { try await manager.set(permission, isOn, for: user) } }))
            }
        } footer: {
            Text("The server applies these in every app this person uses. IPTV added to Rivulet is under People.")
        }
        .disabled(user.isDisabled)
    }

    private func save(_ change: @escaping () async throws -> Void) {
        isSaving = true
        Task {
            defer { isSaving = false }
            do { try await change() } catch { failure = HomeManager.message(for: error) }
        }
    }
}

/// A new account on the server, for someone to sign in with.
private struct IOSNewUserSheet: View {
    let manager: HomeManager
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var password = ""
    @State private var isSaving = false
    @State private var failure: String?

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    IOSFormField("Username", text: $name, prompt: "Required", kind: .username)
                    IOSFormField("Password", text: $password, prompt: "Required", kind: .password)
                } footer: {
                    Text("Creates an account on \(manager.serverName). Give this person the server's address, this name and this password.")
                }
                if let failure { Text(verbatim: failure).foregroundStyle(.red) }
            }
            .disabled(isSaving)
            .navigationTitle("Add User")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add).disabled(isSaving || trimmedName.isEmpty || password.isEmpty)
                }
            }
        }
    }

    private func add() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await manager.addUser(trimmedName, password: password)
                dismiss()
            } catch {
                failure = HomeManager.message(for: error)
            }
        }
    }
}
