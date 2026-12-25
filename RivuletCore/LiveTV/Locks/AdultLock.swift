// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Combine
import Foundation

/// Keeps the pornography of the IPTV sources out of every page, list and search, channels, films and series alike,
/// from the start and until a code is typed. It has its own code, apart from the folders' (`FolderLockStore`), and
/// everything else stays in sight, whatever its age rating. Its choices and its code belong to this device.
@MainActor
final class AdultLock: ObservableObject {
    static let shared = AdultLock()
    nonisolated static let storageKey = "iptvAdultFolders"

    /// What the viewer says of a folder, over what `AdultContent` makes of it.
    enum Choice: Hashable { case automatic, adult, notAdult }

    private struct Choices: Codable, Equatable {
        var adult: Set<ChannelFolder> = []
        var cleared: Set<ChannelFolder> = []
        var hasCode = false
    }

    @Published private var choices: Choices
    /// By the place it was found in: the channels, or one subscription's films and series.
    @Published private var found: [String: AdultContent.Found] = [:]
    @Published private(set) var shield = AdultShield()
    private(set) var isOpen = false
    /// Set at launch by an app that can also open the lock.
    var isActive: Bool { didSet { update() } }

    private let defaults: UserDefaults
    private let code: LockCode
    /// A child never opens it, code or not. Replaced in tests.
    var isForChild: () -> Bool = { ViewerStore.shared.childAge != nil }

    init(defaults: UserDefaults = .standard, vault: LockCode.Vault = .keychain("iptvAdultCode"), isActive: Bool = false) {
        self.defaults = defaults
        self.isActive = isActive
        code = LockCode(vault)
        choices = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(Choices.self, from: $0) } ?? Choices()
        update()
    }

    // MARK: What is locked

    private var folders: Set<ChannelFolder> {
        choices.adult.union(found.values.flatMap(\.folders)).subtracting(choices.cleared)
    }

    /// They hold a few adult titles among others.
    private var mixed: Set<ChannelFolder> {
        Set(found.values.flatMap(\.mixed)).subtracting(choices.cleared)
    }

    var locksSomething: Bool { isActive && !isForChild() && !(folders.isEmpty && mixed.isEmpty) }
    func isAdult(_ folder: ChannelFolder) -> Bool { folders.contains(folder) }
    /// Before the viewer had a say.
    func looksAdult(_ folder: ChannelFolder) -> Bool { found.values.contains { $0.folders.contains(folder) } }

    func note(_ content: AdultContent.Found, from place: String) {
        guard found[place] != content else { return }
        found[place] = content
        update()
    }

    func choice(for folder: ChannelFolder) -> Choice {
        choices.adult.contains(folder) ? .adult : choices.cleared.contains(folder) ? .notAdult : .automatic
    }

    /// Shutting a folder away needs no code, letting one out does.
    func choose(_ choice: Choice, for folder: ChannelFolder) {
        guard isOpen || choice == .adult || choice == .automatic && self.choice(for: folder) == .notAdult else { return }
        choices.adult.remove(folder)
        choices.cleared.remove(folder)
        switch choice {
        case .automatic: break
        case .adult: choices.adult.insert(folder)
        case .notAdult: choices.cleared.insert(folder)
        }
        save()
    }

    // MARK: Code

    /// Nobody chose a code yet: all stays hidden until someone does. One left in the Keychain by an earlier install
    /// does not count.
    var needsCode: Bool { !choices.hasCode || !code.isChosen }

    /// Chooses the first code, and opens the lock to whoever did.
    func create(code new: String) -> Bool {
        guard !isForChild(), needsCode, code.choose(new) else { return false }
        choices.hasCode = true
        isOpen = true
        save()
        return true
    }

    func open(with typed: String, now: Date = Date()) -> LockCode.Attempt {
        guard !needsCode, !isForChild() else { return .wrongCode }
        let attempt = code.attempt(typed, now: now)
        if attempt == .opened {
            isOpen = true
            update()
        }
        return attempt
    }

    /// Only while open. False when it could not be saved.
    func changeCode(to new: String) -> Bool { isOpen && code.choose(new) }

    /// True when it was open.
    @discardableResult
    func lockAgain() -> Bool {
        guard isOpen else { return false }
        isOpen = false
        update()
        return true
    }

    /// The source is gone. With the last one goes the code: whoever adds a source again has its login, which is the way
    /// back from a forgotten code.
    func forget(sourceId: String, isLast: Bool) {
        choices.adult = choices.adult.filter { $0.sourceId != sourceId }
        choices.cleared = choices.cleared.filter { $0.sourceId != sourceId }
        if isLast {
            code.forget()
            choices.hasCode = false
            isOpen = false
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(choices) { defaults.set(data, forKey: Self.storageKey) }
        update()
    }

    /// What the lock hides when it is shut, open for now or not.
    var whenShut: AdultShield { AdultShield(isUp: true, folders: folders, cleared: choices.cleared) }

    private func update() {
        let new = isActive && !isOpen ? whenShut : AdultShield()
        if new != shield { shield = new }
    }
}

/// What the lock hides now.
nonisolated struct AdultShield: Codable, Hashable, Sendable {
    var isUp = false
    var folders: Set<ChannelFolder> = []
    var cleared: Set<ChannelFolder> = []

    /// A title marked adult is hidden in any folder, but for those the viewer cleared.
    func hides(_ titleFolders: [ChannelFolder], isAdult: Bool) -> Bool {
        guard isUp else { return false }
        return titleFolders.contains(where: folders.contains) || isAdult && !titleFolders.contains(where: cleared.contains)
    }

    /// What it means for these folders alone.
    func limited(to some: Set<ChannelFolder>) -> AdultShield {
        AdultShield(isUp: isUp, folders: folders.intersection(some), cleared: cleared.intersection(some))
    }

    func hides(_ channel: UnifiedChannel) -> Bool {
        isUp && hides(channel.folder.map { [$0] } ?? [], isAdult: channel.isAdult == true)
    }
}
