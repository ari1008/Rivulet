// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The folders of the IPTV sources the viewer wants read: whole countries, then folder by folder.
nonisolated struct FolderChoice: Codable, Equatable, Sendable {
    var isOn = false
    /// Lowercased ISO codes. With none, every country is read.
    private(set) var countries: Set<String> = []
    /// Chosen one by one, whatever their country.
    private(set) var added: Set<ChannelFolder> = []
    private(set) var removed: Set<ChannelFolder> = []

    /// Everything is read while it is off, or nothing was chosen.
    var readsAll: Bool { !isOn || countries.isEmpty && removed.isEmpty }

    /// What it comes down to: two choices that read the same thing without choosing are one.
    var effective: FolderChoice { readsAll ? FolderChoice() : self }

    /// A folder of no known country is read until the viewer says otherwise.
    func reads(_ folder: ChannelFolder) -> Bool {
        if readsAll || added.contains(folder) { return true }
        if removed.contains(folder) { return false }
        guard !countries.isEmpty, let country = ChannelName.country(ofFolder: folder.title) else { return true }
        return countries.contains(country)
    }

    mutating func set(_ isRead: Bool, country: String) {
        if isRead { countries.insert(country) } else { countries.remove(country) }
        // The country's own word is the last one.
        let isElsewhere = { (folder: ChannelFolder) in ChannelName.country(ofFolder: folder.title) != country }
        added = added.filter(isElsewhere)
        removed = removed.filter(isElsewhere)
    }

    mutating func set(_ isRead: Bool, folder: ChannelFolder) {
        added.remove(folder)
        removed.remove(folder)
        guard reads(folder) != isRead else { return }
        if isRead { added.insert(folder) } else { removed.insert(folder) }
    }

    mutating func forget(sourceId: String) {
        added = added.filter { $0.sourceId != sourceId }
        removed = removed.filter { $0.sourceId != sourceId }
    }
}

/// A folder as its source gave it, left out or not: the choice is made among them, and `AdultContent` judges them whole.
nonisolated struct FolderTally: Codable, Equatable, Sendable {
    let folder: ChannelFolder
    var channels = 0
    var adult = 0
}

/// A country with folders of its own, for the page where they are chosen.
nonisolated struct FolderCountry: Identifiable, Equatable, Sendable {
    let code: String
    let channels: Int
    var id: String { code }

    /// The viewer's own countries first, then by name.
    static func all(in folders: [FolderTally], home: [String] = CountryLineup.homeCountries(), locale: Locale = .current) -> [FolderCountry] {
        var channels: [String: Int] = [:]
        for folder in folders { ChannelName.country(ofFolder: folder.folder.title).map { channels[$0, default: 0] += folder.channels } }
        let named = channels.map { (country: FolderCountry(code: $0, channels: $1), name: CountryLineup.name(of: $0, in: locale),
                                    rank: home.firstIndex(of: $0) ?? home.count) }
        return named.sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map(\.country)
    }
}

/// The choice, and the channels read whatever it says: favorites, lists, recents, planned recordings.
nonisolated struct FolderRules: Equatable, Sendable {
    var choice = FolderChoice()
    var kept: Set<String> = []

    /// Whether channels read under `earlier` have to be read again: the choice is another one, or a channel to keep,
    /// one of those whose id starts with `prefix`, was left out.
    func needsReading(after earlier: FolderRules, of channels: [UnifiedChannel], prefix: String) -> Bool {
        guard choice == earlier.choice else { return true }
        let new: Set<String> = choice.readsAll ? [] : kept.subtracting(earlier.kept).filter { $0.hasPrefix(prefix) }
        return !new.isEmpty && !new.subtracting(channels.map(\.id)).isEmpty
    }
}

/// Goes through a source's channels once: says which are read, and counts every folder on the way.
nonisolated struct FolderReader {
    let rules: FolderRules
    private(set) var folders: [FolderTally] = []
    private var places: [ChannelFolder: (index: Int, isRead: Bool)] = [:]

    init(_ rules: FolderRules) { self.rules = rules }

    /// Every folder of `channels`, by source.
    static func folders(of channels: [UnifiedChannel]) -> [String: [FolderTally]] {
        var reader = FolderReader(FolderRules())
        for channel in channels { _ = reader.reads(channel) }
        return Dictionary(grouping: reader.folders, by: \.folder.sourceId)
    }

    mutating func reads(_ channel: UnifiedChannel) -> Bool {
        guard let folder = channel.folder else { return true }
        let place = places[folder] ?? (folders.count, rules.choice.reads(folder))
        if place.index == folders.count {
            places[folder] = place
            folders.append(FolderTally(folder: folder))
        }
        folders[place.index].channels += 1
        if channel.isAdult == true { folders[place.index].adult += 1 }
        return place.isRead || rules.kept.contains(channel.id)
    }
}
