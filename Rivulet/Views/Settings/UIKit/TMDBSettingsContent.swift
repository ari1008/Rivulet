// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Settings > Servers > TMDB: the person's own API key, for Discover and the collections by streaming service.
extension SettingsContent {

    /// What the Servers page shows beside TMDB.
    static var tmdbStatus: String {
        if TMDBAccount.shared.hasKey { return String(localized: "Connected") }
        return TMDBCredential.bundled == nil ? "" : String(localized: "Built-In Key")
    }

    static var tmdb: [SettingsRowItem] {
        if TMDBAccount.shared.hasKey {
            return [
                SettingsRowItem(id: "tmdbStatus", title: "Status", kind: .info(value: { tmdbStatus })),
                SettingsRowItem(id: "tmdbRemove", title: "Remove Key", kind: .action(destructive: true, handler: { vc in
                    let remove = { (scope: SignOutScope) in
                        Task { @MainActor in
                            await TMDBAccount.shared.disconnect(scope: scope)
                            addSourceDraft = AddSourceDraft()
                            (vc as? SettingsPageViewController)?.reloadRows()
                        }
                    }
                    if CloudSync.shared.isSynced(accountID: TMDBAccount.syncID) {
                        presentSignOutChoice(
                            on: vc, title: String(localized: "Remove your TMDB key?"),
                            message: String(localized: "\"\("TMDB")\" is shared through iCloud. Remove it from this device only, or from every device?"),
                            thisDevice: { _ = remove(.thisDevice) }, everywhere: { _ = remove(.everywhere) })
                        return
                    }
                    let popup = ConfirmationPopupViewController(
                        title: String(localized: "Remove your TMDB key?"), message: String(localized: "You can enter it again at any time."),
                        confirmTitle: String(localized: "Remove Key"), destructive: true) { _ = remove(.thisDevice) }
                    vc.present(popup, animated: true)
                }))
            ]
        }
        guard let draft = addSourceDraft else { return [] }
        let key = EntryStep(id: "tmdbKey", title: "API Key", message: "Create a free key at themoviedb.org/settings/api.",
                            placeholder: "Required", keyboard: .asciiCapable, contentType: .password, isSecure: true,
                            value: { draft.password }, set: { draft.password = $0; draft.status = .idle })
        return [key.row, SettingsRowItem(id: "tmdbConnect", title: draft.status == .checking ? "Connecting…" : "Connect",
                                         kind: .action(destructive: false, handler: { vc in connectTMDB(draft, on: vc) }))]
    }

    private static func connectTMDB(_ draft: AddSourceDraft, on vc: UIViewController) {
        guard draft.status != .checking else { return }
        let page = vc as? SettingsPageViewController
        draft.status = .checking
        page?.reloadRows()
        Task { @MainActor in
            do {
                try await TMDBAccount.shared.connect(draft.password)
                finish(page, draft: draft)
            } catch {
                fail(draft, page: page, title: String(localized: "Couldn't Connect"), message: error.localizedDescription)
            }
        }
    }
}
