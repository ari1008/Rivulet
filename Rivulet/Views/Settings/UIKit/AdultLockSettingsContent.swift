// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// Settings > Live TV > Adult Content: opens and shuts the lock (`AdultLock`), once the sources hold something it hides.
extension SettingsContent {
    static var adultLockRows: [SettingsRowItem] {
        let lock = AdultLock.shared
        guard lock.locksSomething else { return [] }
        return [SettingsRowItem(id: "adultContent", title: "Adult Content", kind: .selectable(
            isSelected: { false }, value: { lock.isOpen ? String(localized: "Shown") : String(localized: "Hidden") }, handler: { vc in
                if lock.isOpen {
                    lock.lockAgain()
                    (vc as? SettingsPageViewController)?.reloadRows()
                } else if lock.needsCode {
                    askCode(on: vc, title: String(localized: "Create a Code"),
                            message: String(localized: "4 to 8 digits. The code shows adult channels, movies and shows until you leave the app. If you forget it, remove your IPTV sources and add them again.")) {
                        lock.create(code: $0) ? nil : String(localized: "The code must have 4 to 8 digits.")
                    }
                } else {
                    askCode(on: vc, title: String(localized: "Adult Content"), message: nil) { lock.open(with: $0).problem }
                }
            }))]
    }

    /// Asks again, saying why, until `use` takes the code (nil) or the viewer gives up.
    private static func askCode(on vc: UIViewController, title: String, message: String?, use: @escaping (String) -> String?) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addTextField {
            $0.isSecureTextEntry = true
            $0.keyboardType = .numberPad
            $0.placeholder = String(localized: "Code")
        }
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak vc, weak alert] _ in
            guard let vc else { return }
            if let problem = use(alert?.textFields?.first?.text ?? "") {
                askCode(on: vc, title: title, message: problem, use: use)
            } else {
                (vc as? SettingsPageViewController)?.reloadRows()
            }
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        vc.present(alert, animated: true)
    }
}
