// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Settings > Manage, for the administrator of the Emby server: who is watching, the requests to answer, the users.
extension SettingsContent {
    private static var manager: HomeManager?
    private static var openedUserID: String?

    static var manageRow: [SettingsRowItem] {
        guard HomeManager.isOffered else { return [] }
        return [SettingsRowItem(id: "cat_manage", title: "Manage",
                                kind: .navigationAction(.manage, value: nil, prepare: { manager = HomeManager() }))]
    }

    /// Nil once someone else is here.
    private static var openManager: HomeManager? { HomeManager.isOffered ? manager : nil }

    static func loadManager(reload: @escaping () -> Void) {
        Task { @MainActor in
            await openManager?.load()
            reload()
        }
    }

    static var manage: [SettingsRowItem] {
        guard let manager = openManager else { return [] }
        guard manager.hasLoaded else {
            // Selectable, not .info: focus needs somewhere to be until the page is loaded.
            return [SettingsRowItem(id: "manageLoading", title: "Loading…", kind: .action(destructive: false, handler: { _ in }))]
        }
        var rows = [SettingsRowItem]()
        if let failure = manager.failure { rows.append(SettingsRowItem(id: "manageFailure", verbatim: failure, kind: .info(value: { "" }))) }
        rows.append(.header("Watching Now"))
        rows += manager.sessions.map { session in
            SettingsRowItem(id: "managedSession_\(session.id)", verbatim: "\(session.userName) · \(session.title)",
                            kind: .info(value: { session.device }))
        }
        if manager.sessions.isEmpty { rows.append(SettingsRowItem(id: "manageNobody", title: "Nobody is watching.", kind: .info(value: { "" }))) }
        if manager.answersRequests {
            rows.append(.header("Requests"))
            rows += manager.pending.map(pendingRow)
            if manager.pending.isEmpty {
                rows.append(SettingsRowItem(id: "manageNoRequests", title: "Nothing is waiting for an answer.", kind: .info(value: { "" })))
            }
        }
        rows.append(.header("Users"))
        rows += manager.users.map { user in
            SettingsRowItem(id: "managedUser_\(user.id)", verbatim: user.name, kind: .navigationAction(.managedUser, value: {
                user.isAdministrator ? String(localized: "Administrator") : user.isDisabled ? String(localized: "Can't Sign In") : ""
            }, prepare: { openedUserID = user.id }))
        }
        rows.append(SettingsRowItem(id: "manageAddUser", title: "Add User", kind: .navigationAction(
            .manageAddUser, value: nil, prepare: { addSourceDraft = AddSourceDraft() })))
        return rows
    }

    private static func pendingRow(_ pending: HomeManager.Pending) -> SettingsRowItem {
        let name = pending.request.requestedBy?.displayName ?? ""
        return SettingsRowItem(id: "managedRequest_\(pending.id)", verbatim: pending.title.title, kind: .selectable(
            isSelected: { false }, value: { name }, handler: { vc in
                let answer = { (accept: Bool) in
                    change(on: vc, failure: String(localized: "Couldn't Answer")) { try await $0.answer(pending, accept: accept) }
                }
                vc.present(ConfirmationPopupViewController(
                    title: pending.title.title,
                    message: String(localized: "Requested by \(name)"), confirmTitle: String(localized: "Accept"),
                    alternateTitle: String(localized: "Decline"), onAlternate: { answer(false) }, width: 1160,
                    onConfirm: { answer(true) }), animated: true)
            }))
    }

    /// What one user may do. The server applies it, in every app.
    static var managedUser: [SettingsRowItem] {
        guard let manager = openManager, let id = openedUserID, let user = manager.users.first(where: { $0.id == id }) else { return [] }
        let current = { manager.users.first { $0.id == id } ?? user }
        guard manager.canLimit(user) else {
            // Selectable for the same reason: it is the page's only row.
            return [SettingsRowItem(id: "managedAdministrator", title: "Administrator", kind: .selectable(
                isSelected: { false }, value: { String(localized: "No Limit") }, handler: { _ in }))]
        }
        func toggle(_ id: String, _ title: String, get: @escaping (ManagedUser) -> Bool,
                    set: @escaping (HomeManager, Bool) async throws -> Void) -> SettingsRowItem {
            SettingsRowItem(id: id, verbatim: title, kind: .toggle(get: { get(current()) }, set: { _ in }, didChange: { _, vc in
                let isOn = !get(current())
                change(on: vc, failure: String(localized: "Couldn't Save")) { try await set($0, isOn) }
            }))
        }
        return [
            toggle("managedSignIn", String(localized: "Can Sign In"), get: { !$0.isDisabled }) { try await $0.setDisabled(!$1, for: current()) },
            SettingsRowItem(id: "managedScreens", title: "Screens at Once", kind: .selectable(
                isSelected: { false }, value: { current().streamLimit?.formatted() ?? String(localized: "No Limit") }, handler: { vc in
                    let choices = [nil] + ManagedUser.streamLimits(with: current().streamLimit).map(Optional.some)
                    let next = choices[((choices.firstIndex(of: current().streamLimit) ?? 0) + 1) % choices.count]
                    change(on: vc, failure: String(localized: "Couldn't Save")) { try await $0.setStreamLimit(next, for: current()) }
                })),
        ] + ManagedUser.Permission.allCases.map { permission in
            toggle("managed_\(permission.rawValue)", permission.title, get: { $0.allows(permission) }) {
                try await $0.set(permission, $1, for: current())
            }
        }
    }

    /// Runs a change on the server, then shows what the server now has.
    private static func change(on vc: UIViewController, failure title: String, _ action: @escaping (HomeManager) async throws -> Void) {
        guard let manager = openManager else { return }
        let page = vc as? SettingsPageViewController
        Task { @MainActor in
            do {
                try await action(manager)
                page?.reloadRows()
            } catch {
                fail(nil, page: page, title: title, message: HomeManager.message(for: error))
            }
        }
    }

    /// A new account on the server, for someone to sign in with.
    static var manageAddUser: [SettingsRowItem] {
        guard let manager = openManager, let draft = addSourceDraft else { return [] }
        return [
            EntryStep(id: "managedNewName", title: "Username", message: "The name this person will sign in with.",
                      placeholder: "Required", keyboard: .asciiCapable, contentType: .username,
                      value: { draft.username }, set: { draft.username = $0 }).row,
            EntryStep(id: "managedNewPassword", title: "Password", message: "The password this person will sign in with.",
                      placeholder: "Required", keyboard: .asciiCapable, contentType: .password, isSecure: true,
                      value: { draft.password }, set: { draft.password = $0 }).row,
            SettingsRowItem(id: "managedCreate", title: "Add User", kind: .action(destructive: false, handler: { vc in
                let page = vc as? SettingsPageViewController
                let name = draft.username.trimmingCharacters(in: .whitespacesAndNewlines)
                guard draft.status != .checking else { return }
                guard !name.isEmpty, !draft.password.isEmpty else {
                    return fail(draft, page: page, title: String(localized: "Couldn't Add User"),
                                message: String(localized: "Enter a name and a password."))
                }
                draft.status = .checking
                Task { @MainActor in
                    do {
                        try await manager.addUser(name, password: draft.password)
                        finish(page, draft: draft)
                    } catch {
                        fail(draft, page: page, title: String(localized: "Couldn't Add User"), message: HomeManager.message(for: error))
                    }
                }
            })),
        ]
    }
}
