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

    /// By reference, so everyone's titles can share one copy (`CreditPool`): a large library has a million credits.
    fileprivate final class Person: Hashable, Sendable {
        let id: String
        let name: String
        /// As text, several times smaller than a URL.
        let photo: String?

        init(id: String, name: String, photo: String?) {
            self.id = id
            self.name = name
            self.photo = photo
        }

        static func == (a: Person, b: Person) -> Bool { a === b || (a.id == b.id && a.name == b.name && a.photo == b.photo) }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
            hasher.combine(name)
        }
    }

    fileprivate let person: Person
    let job: Job

    var id: String { person.id }
    var name: String { person.name }
    var hasPhoto: Bool { person.photo != nil }
    var imageURL: URL? { person.photo.flatMap(URL.init(string:)) }

    init(id: String, name: String, job: Job, imageURL: URL?) {
        self.init(person: Person(id: id, name: name, photo: imageURL?.absoluteString), job: job)
    }

    fileprivate init(person: Person, job: Job) {
        self.person = person
        self.job = job
    }

    private enum CodingKeys: String, CodingKey { case id, name, job, photo }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(person: Person(id: try values.decode(String.self, forKey: .id), name: try values.decode(String.self, forKey: .name),
                                 photo: try values.decodeIfPresent(String.self, forKey: .photo)),
                  job: try values.decode(Job.self, forKey: .job))
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(job, forKey: .job)
        try values.encodeIfPresent(person.photo, forKey: .photo)
    }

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

/// Gives the credits of one person one copy of their name and photo.
nonisolated struct CreditPool {
    private var people = Set<CatalogCredit.Person>()

    mutating func share(_ credits: [CatalogCredit]) -> [CatalogCredit] {
        credits.map { CatalogCredit(person: people.insert($0.person).memberAfterInsert, job: $0.job) }
    }
}
