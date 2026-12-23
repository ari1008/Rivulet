// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import UIKit

/// What a title of Seerr offers: what it is, where it stands, Watch once it has arrived, and Request. A show can be asked for season by season.
@MainActor
enum RequestTitleMenu {
    /// `title` comes from its own page: a list's entry does not know the seasons.
    static func make(for title: SeerrTitle, status: SeerrAvailability, sourceFrame: CGRect?,
                     watch: @escaping () -> Void, request: @escaping ([Int]) -> Void, cancel: (() -> Void)?) -> UIViewController {
        var actions = [.available, .partiallyAvailable].contains(title.availability)
            ? [TileMenuAction(title: "Watch", systemImage: "play.fill", handler: watch)] : []
        if title.canRequest { actions += requests(for: title, request) }
        if let cancel {
            actions.append(TileMenuAction(title: "Cancel Request", systemImage: "xmark.circle", destructive: true, handler: cancel))
        }
        // A menu needs a row to focus, even with nothing left to ask for.
        if actions.isEmpty { actions = [TileMenuAction(title: "Close", systemImage: "xmark", handler: {})] }
        return TileMenuPopupViewController(
            sections: [actions], sourceFrame: sourceFrame,
            header: TileMenuHeader(title: title.title,
                                   detail: [title.facts, status.label ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                                   summary: title.overview))
    }

    private static func requests(for title: SeerrTitle, _ request: @escaping ([Int]) -> Void) -> [TileMenuAction] {
        guard title.id.type == .tv else {
            return [TileMenuAction(title: "Request", systemImage: "plus") { request([]) }]
        }
        let seasons = title.requestableSeasons.map(\.seasonNumber).sorted()
        let each = seasons.map { number in
            TileMenuAction(title: "Request Season \(number)", systemImage: "plus") { request([number]) }
        }
        guard seasons.count > 1 else { return each }
        return [TileMenuAction(title: "Request All Seasons", systemImage: "plus.square.on.square") { request(seasons) }] + each
    }
}
