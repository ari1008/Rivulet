// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI
import UIKit

/// Settings > Appearance > People: who shares the app. For the first person.
extension SettingsContent {
    /// The person whose page is open.
    private static var openedViewerID: String?

    /// Hands the app to someone else, once several people share it.
    static var viewerRows: [SettingsRowItem] {
        let store = ViewerStore.shared
        guard store.isShared else { return [] }
        return [SettingsRowItem(id: "viewer", title: "Person", kind: .selectable(
            isSelected: { false }, value: { store.active?.name ?? "" }, handler: presentPeople))]
    }

    private static func presentPeople(on vc: UIViewController) {
        let host = UIHostingController(rootView: ProfilePickerOverlay(
            isPresented: Binding(get: { true }, set: { [weak vc] shown in if !shown { vc?.dismiss(animated: true) } }),
            shows: .people, canCancel: true))
        host.modalPresentationStyle = .fullScreen
        vc.present(host, animated: true)
    }

    static var people: [SettingsRowItem] {
        ViewerStore.shared.viewers.map { viewer in
            SettingsRowItem(id: "person_\(viewer.id)", verbatim: viewer.name, kind: .navigationAction(
                .person, value: { viewer.code == nil ? "" : String(localized: "Has a code") }, prepare: { openedViewerID = viewer.id }))
        } + [
            // Not a .textEntry, which would show "Not set" beside a button.
            SettingsRowItem(id: "addPerson", title: "Add a Person", kind: .action(destructive: false, handler: presentNewPerson)),
        ]
    }

    private static func presentNewPerson(on vc: UIViewController) {
        vc.present(TextEntryViewController(title: String(localized: "Add a Person"), message: nil, initialText: "") { [weak vc] name in
            ViewerStore.shared.add(name)
            (vc as? SettingsPageViewController)?.reloadRows()
        }, animated: true)
    }

    static var person: [SettingsRowItem] {
        let store = ViewerStore.shared
        guard let id = openedViewerID, let viewer = store.viewers.first(where: { $0.id == id }) else { return [] }
        let current = { store.viewers.first { $0.id == id } }
        var rows = [
            SettingsRowItem(id: "personName", title: "Name", kind: .textEntry(
                value: { current()?.name ?? "" }, placeholder: "", hint: nil, suggestions: [], keyboardType: .default) { store.rename(id, to: $0) }),
            SettingsRowItem(id: "personCode", title: "Code", kind: .textEntry(
                value: { current()?.code == nil ? "" : "set" }, placeholder: String(localized: "None"),
                hint: String(localized: "Four digits, or nothing to remove the code."), suggestions: [], keyboardType: .numberPad, isSecure: true) { typed in
                    if typed.isEmpty || ViewerCode.isValid(typed) { store.setCode(typed.isEmpty ? nil : typed, of: id) }
                }),
        ]
        guard !viewer.isFirst else { return rows }
        rows += [
            SettingsRowItem(id: "personChild", title: "Child", kind: .cycle(
                value: { current()?.childAge.map { String(localized: "\($0) and Under") } ?? String(localized: "No") },
                next: {
                    let ages = [nil] + AgeRating.choices.map(Optional.some)
                    store.setChildAge(ages[((ages.firstIndex(of: current()?.childAge) ?? 0) + 1) % ages.count], of: id)
                })),
            SettingsRowItem(id: "personLiveTV", title: "Live TV and IPTV", kind: .toggle(
                get: { current()?.seesLiveTV ?? true }, set: { store.setSeesLiveTV($0, of: id) })),
        ]
        rows += OtherServerKind.all.filter { $0.account() != nil }.map { server in
            let mine = { current()?.serverUsers?[server.kind.rawValue] }
            return SettingsRowItem(id: "personUser_\(server.kind.rawValue)", title: "\(server.kind.displayName) User", kind: .cycle(
                value: { server.users().first { $0.id == mine() }?.name ?? String(localized: "Same as \(store.first?.name ?? "")") },
                next: {
                    let choices = [nil] + server.users().filter { !$0.isActive }.map { Optional($0.id) }
                    let next = (choices.firstIndex(of: mine()) ?? -1) + 1
                    store.setServerUser(choices[next % choices.count], on: server.kind, of: id)
                }))
        }
        rows.append(SettingsRowItem(id: "deletePerson", title: "Delete This Person", kind: .action(destructive: true) { vc in
            presentConfirm(on: vc, title: "Delete this person?",
                           message: "The teams, favorites, lists and tracking accounts of \(viewer.name) will be removed.",
                           confirmTitle: "Delete", destructive: true) {
                store.delete(viewer)
                (vc as? SettingsPageViewController)?.onPop?()
            }
        }))
        return rows
    }
}
