// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A library title as the on-device catalog keeps it: the list item, who made it and who it is by.
nonisolated struct CatalogEntry: Codable, Sendable {
    var item: MediaItem
    var credits: [CatalogCredit] = []
    /// Studios and networks as the server names them ("Netflix", "Walt Disney Pictures").
    var studios: [String] = []
    /// Where it was made, as region codes ("FR").
    var countries: [String] = []
}

/// Someone credited on a title.
nonisolated struct CatalogCredit: Codable, Hashable, Sendable {
    enum Job: String, Codable, Sendable { case actor, director, writer }

    let id: String
    let name: String
    let job: Job
    let imageURL: URL?

    /// Billing beyond this is extras: it would grow the index more than it helps a search.
    static let actorLimit = 15

    /// The first `actorLimit` actors, and everyone else.
    static func capped(_ credits: [CatalogCredit]) -> [CatalogCredit] {
        var actors = 0
        return credits.filter { credit in
            guard credit.job == .actor else { return true }
            actors += 1
            return actors <= actorLimit
        }
    }

    /// The job behind a Jellyfin or Emby `People` type; nil for the crew nobody searches for.
    static func job(personType: String?) -> Job? {
        switch personType {
        case "Actor", "GuestStar": .actor
        case "Director": .director
        case "Writer", "Author", "Creator": .writer
        default: nil
        }
    }

    func person(providerID: String) -> MediaPerson {
        var person = MediaPerson(id: id, name: name, role: nil, imageURL: imageURL, providerID: providerID)
        if job != .actor { person.originFilter = job.rawValue }
        return person
    }
}
