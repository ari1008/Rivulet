// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// What can be done with the viewer's lists of channels: make one, fill it, rename it, delete it.
@MainActor
enum ChannelListMenu {
    private static var store: ChannelListStore { .shared }

    /// Asks for a name, then makes the list with `channel` already in it.
    static func makeList(with channel: UnifiedChannel? = nil, from host: UIViewController, onMade: @escaping (ChannelList) -> Void = { _ in }) {
        askName(title: String(localized: "New List"), from: host) { name in
            store.create(named: name, with: [channel?.id].compactMap(\.self)).map(onMade)
        }
    }

    static func present(for list: ChannelList, sourceFrame: CGRect?, from host: UIViewController, onFill: @escaping () -> Void) {
        let edit = [
            TileMenuAction(title: "Add Channels", systemImage: "plus", handler: onFill),
            TileMenuAction(title: "Rename List", systemImage: "pencil") { [weak host] in
                guard let host else { return }
                askName(title: String(localized: "Rename List"), current: list.name, from: host) { store.rename(list.id, to: $0) }
            },
        ]
        let delete = TileMenuAction(title: "Delete List", systemImage: "trash", destructive: true) { [weak host] in
            host?.present(ConfirmationPopupViewController(
                title: String(localized: "Delete List"),
                message: String(localized: "“\(list.name)” will be deleted. Its channels stay in your sources."),
                confirmTitle: String(localized: "Delete"), destructive: true,
                onConfirm: { store.delete(list.id) }), animated: true)
        }
        host.present(TileMenuPopupViewController(sections: [edit, [delete]], sourceFrame: sourceFrame,
                                                 header: TileMenuHeader(title: list.name, detail: "")), animated: false)
    }

    private static func askName(title: String, current: String = "", from host: UIViewController, onCommit: @escaping (String) -> Void) {
        host.present(TextEntryViewController(title: title, fieldName: String(localized: "List Name"), initialText: current,
                                             allowsEmpty: false, onCommit: onCommit), animated: true)
    }
}
