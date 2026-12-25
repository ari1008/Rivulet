// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Settings > Servers > Seerr. Signed out: the address, then the account to use.
/// Signed in: the server, the user and Sign Out.
extension SettingsContent {

    /// How the form signs in. Its fields live in the shared draft.
    private static var seerrMethod = SeerrSession.SignInMethod.mediaServer

    /// The home's server, for anyone but the first person: they only have an account of their own to give.
    private static var seerrHome: URL? { ViewerStore.shared.isManager ? nil : SeerrSession.shared.homeServer }

    /// Before the page opens outside of Settings, for someone who has no Servers page.
    static func prepareSeerr() {
        let draft = AddSourceDraft()
        draft.serverURL = seerrHome?.absoluteString ?? ""
        seerrMethod = .mediaServer
        addSourceDraft = draft
    }

    static var seerr: [SettingsRowItem] {
        if let account = SeerrSession.shared.account {
            return [
                SettingsRowItem(id: "seerrServerInfo", title: "Server", kind: .info(value: { account.serverName })),
                SettingsRowItem(id: "seerrUserInfo", title: "User", kind: .info(value: { account.userName })),
                SettingsRowItem(id: "seerrSignOut", title: "Sign Out", kind: .action(destructive: true, handler: { vc in
                    let popup = ConfirmationPopupViewController(
                        title: String(localized: "Sign out of Seerr?"), message: String(localized: "You can sign back in at any time."),
                        confirmTitle: String(localized: "Sign Out"), destructive: true) {
                            SeerrSession.shared.signOut()
                            addSourceDraft = AddSourceDraft()
                            (vc as? SettingsPageViewController)?.reloadRows()
                        }
                    vc.present(popup, animated: true)
                }))
            ]
        }
        guard let draft = addSourceDraft else { return [] }
        return (seerrHome == nil ? [seerrAddress(draft).row] : []) + [.header("Sign In With")] + seerrMethods(draft) + seerrAccount(draft).map(\.row) + [
            SettingsRowItem(id: "seerrSignIn", title: draft.status == .checking ? "Signing In…" : "Sign In",
                            kind: .action(destructive: false, handler: { vc in signInSeerr(draft, on: vc) }))
        ]
    }

    private static func seerrMethods(_ draft: AddSourceDraft) -> [SettingsRowItem] {
        func row(_ id: String, _ title: String.LocalizationValue, _ method: SeerrSession.SignInMethod) -> SettingsRowItem {
            SettingsRowItem(id: id, title: title, kind: .selectable(
                isSelected: { seerrMethod == method }, value: { nil }, handler: { _ in
                    guard seerrMethod != method else { return }
                    seerrMethod = method
                    draft.password = ""
                }))
        }
        return [
            row("seerrWithMediaServer", "Emby or Jellyfin Account", .mediaServer),
            row("seerrWithAccount", "Seerr Account", .seerr),
        ] + (seerrHome == nil ? [row("seerrWithKey", "API Key", .apiKey)] : [])
    }

    private static func seerrAddress(_ draft: AddSourceDraft) -> EntryStep {
        EntryStep(id: "seerrURL", title: "Server Address",
                  message: "Your Seerr server's address, with its port. Overseerr and Jellyseerr work too.",
                  placeholder: "Required", keyboard: .URL, contentType: .URL,
                  value: { draft.serverURL }, set: { draft.serverURL = $0; draft.status = .idle })
    }

    private static func seerrAccount(_ draft: AddSourceDraft) -> [EntryStep] {
        func user(_ title: String.LocalizationValue, _ message: String.LocalizationValue) -> EntryStep {
            EntryStep(id: "seerrUsername", title: title, message: message, placeholder: "Required",
                      keyboard: .asciiCapable, contentType: .username,
                      value: { draft.username }, set: { draft.username = $0; draft.status = .idle })
        }
        func secret(_ title: String.LocalizationValue, _ message: String.LocalizationValue,
                    placeholder: String.LocalizationValue = "Required") -> EntryStep {
            EntryStep(id: "seerrPassword", title: title, message: message, placeholder: placeholder,
                      keyboard: .asciiCapable, contentType: .password, isSecure: true,
                      value: { draft.password }, set: { draft.password = $0; draft.status = .idle })
        }
        return switch seerrMethod {
        case .mediaServer: [user("Username", "Enter your Emby or Jellyfin username."),
                            secret("Password", "Enter your Emby or Jellyfin password. Leave it empty if you have none.", placeholder: "None")]
        case .seerr: [user("Email", "Enter the email of your Seerr account."),
                      secret("Password", "Enter the password of your Seerr account.")]
        case .apiKey: [secret("API Key", "In Seerr, open Settings > General. The key acts as the server's owner.")]
        }
    }

    private static func signInSeerr(_ draft: AddSourceDraft, on vc: UIViewController) {
        guard draft.status != .checking else { return }
        let page = vc as? SettingsPageViewController
        let user = draft.username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.serverURL.isEmpty, seerrMethod == .apiKey ? !draft.password.isEmpty : !user.isEmpty else {
            return fail(draft, page: page, title: String(localized: "Couldn't Sign In"),
                        message: String(localized: "Enter your server's address and your account."))
        }
        draft.status = .checking
        page?.reloadRows()
        Task { @MainActor in
            do {
                try await SeerrSession.shared.signIn(address: draft.serverURL, method: seerrMethod, user: user, secret: draft.password)
                finish(page, draft: draft)
            } catch {
                fail(draft, page: page, title: String(localized: "Couldn't Sign In"), message: error.localizedDescription)
            }
        }
    }
}
