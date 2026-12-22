// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

//
//  EmbyConnectSettingsContent.swift
//  Rivulet
//
//  Settings > Servers > Emby Server > Sign in with Emby Connect: email and
//  password, then the linked servers when there are several. The sign-in
//  itself is `EmbyConnect` in RivuletCore.
//

import UIKit

extension SettingsContent {
    /// The servers to choose from, once Emby Connect listed more than one.
    static var embyConnectServers: [EmbyConnectServer] = []

    static var embyConnectRow: SettingsRowItem {
        SettingsRowItem(id: "embyConnect", title: "Sign in with \("Emby Connect")",
                        kind: .navigationAction(.embyConnect, value: nil, prepare: {
            addSourceDraft = AddSourceDraft()
            embyConnectServers = []
        }))
    }

    static var embyConnect: [SettingsRowItem] {
        guard let draft = addSourceDraft else { return [] }
        let isChecking = draft.status == .checking
        guard embyConnectServers.isEmpty else {
            return [.header(isChecking ? "Signing In…" : "Choose a Server")] + embyConnectServers.map { server in
                SettingsRowItem(id: "embyConnectServer_\(server.systemID)", verbatim: server.name,
                                kind: .action(destructive: false, handler: { vc in
                    runEmbyConnect(draft, on: vc) { try await connect(server, draft: draft, on: $0) }
                }))
            }
        }
        return embyConnectSteps(draft).map(\.row) + [
            showPasswordRow(draft),
            SettingsRowItem(id: "embyConnectSignIn", title: isChecking ? "Signing In…" : "Sign In",
                            kind: .action(destructive: false, handler: { vc in findEmbyConnectServers(draft, on: vc) }))
        ]
    }

    static func embyConnectSteps(_ draft: AddSourceDraft) -> [EntryStep] {
        [
            EntryStep(id: "embyConnectUsername", title: "Email or Username",
                      message: "Your Emby Connect email or username.",
                      placeholder: "Required", keyboard: .emailAddress, contentType: .username,
                      value: { draft.username }, set: { draft.username = $0; draft.status = .idle }),
            EntryStep(id: "embyConnectPassword", title: "Password",
                      message: "Used once, to sign in. Rivulet does not keep it.",
                      placeholder: "Required", keyboard: .asciiCapable, contentType: .password, isSecure: !draft.showsPassword,
                      value: { draft.password }, set: { draft.password = $0; draft.status = .idle })
        ]
    }

    private static func findEmbyConnectServers(_ draft: AddSourceDraft, on vc: UIViewController) {
        let username = draft.username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !draft.password.isEmpty else {
            fail(draft, page: vc as? SettingsPageViewController, title: String(localized: "Couldn't Sign In"),
                 message: String(localized: "Enter your email and password."))
            return
        }
        runEmbyConnect(draft, on: vc) { page in
            let servers = try await EmbyConnect.servers(nameOrEmail: username, password: draft.password)
            // The form was left while the list loaded: nothing may sign in behind the user's back.
            guard addSourceDraft === draft else { return }
            if servers.count == 1 {
                try await connect(servers[0], draft: draft, on: page)
            } else {
                draft.password = ""
                embyConnectServers = servers
            }
        }
    }

    private static func connect(_ server: EmbyConnectServer, draft: AddSourceDraft, on page: SettingsPageViewController?) async throws {
        _ = try await EmbySession.signIn(connect: server)
        guard addSourceDraft === draft else { return }
        addSourceDraft = nil
        embyConnectServers = []
        // Back past the address form, as that form's own sign-in leaves it.
        page?.onPopTwo?()
    }

    private static func runEmbyConnect(_ draft: AddSourceDraft, on vc: UIViewController,
                                       _ work: @escaping (SettingsPageViewController?) async throws -> Void) {
        guard draft.status != .checking else { return }
        let page = vc as? SettingsPageViewController
        draft.status = .checking
        page?.reloadRows()
        Task { @MainActor in
            do {
                try await work(page)
                draft.status = .idle
                page?.reloadRows()
            } catch {
                fail(draft, page: page, title: String(localized: "Couldn't Sign In"), message: EmbyConnect.failureMessage(for: error))
            }
        }
    }
}
