// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Combine
import Foundation

/// Folders kept behind a code. While they are locked their channels are out of every page, list and search
/// (`LiveTVDataStore.channels`). One code opens them all, until the app is left or `lockAgain`.
/// The folders and the code belong to this device and are not synced.
@MainActor
final class FolderLockStore: ObservableObject {
    static let shared = FolderLockStore()
    nonisolated static let storageKey = "liveTVLockedFolders"
    nonisolated static let codeLength = 4...8

    enum Attempt: Equatable {
        case opened
        case wrongCode
        /// Too many wrong codes: none is read before then.
        case tooSoon(until: Date)
    }

    /// Where the code is kept. The Keychain, but for tests.
    struct CodeVault {
        var read: () -> String?
        /// False when it could not be saved; nil forgets the code.
        var write: (String?) -> Bool

        static let keychain = CodeVault(
            read: { KeychainHelper.get(key) },
            write: { code in code.map { KeychainHelper.set($0, forKey: key) } ?? KeychainHelper.delete(key) }
        )
        private static let key = "liveTVFolderCode"
    }

    /// Every folder behind the code, open for now or not.
    @Published private(set) var folders: Set<ChannelFolder>
    /// The folders whose channels are out of sight now.
    @Published private(set) var hidden: Set<ChannelFolder> = []
    private(set) var isOpen = false

    private let defaults: UserDefaults
    private let vault: CodeVault
    private var wrongCodes = 0
    private var waitsUntil = Date.distantPast
    private static let freeTries = 5
    private static let wait: TimeInterval = 60

    init(defaults: UserDefaults = .standard, vault: CodeVault = .keychain) {
        self.defaults = defaults
        self.vault = vault
        folders = SyncMerge.decode(Set<ChannelFolder>.self, defaults.data(forKey: Self.storageKey)) ?? []
        update()
    }

    /// A first folder needs a code to be chosen.
    var needsCode: Bool { folders.isEmpty || vault.read() == nil }

    nonisolated static func isValid(_ code: String) -> Bool {
        codeLength.contains(code.count) && code.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Puts a folder behind the code already chosen, or behind `newCode`. False when the code could not be saved.
    @discardableResult
    func lock(_ folder: ChannelFolder, newCode: String? = nil) -> Bool {
        if let newCode {
            guard Self.isValid(newCode), vault.write(newCode) else { return false }
            isOpen = false
        }
        folders.insert(folder)
        save()
        return true
    }

    /// Takes a folder out from behind the code. Only while the folders are open.
    func removeLock(from folder: ChannelFolder) {
        guard isOpen else { return }
        drop { $0 == folder }
    }

    func open(with code: String, now: Date = Date()) -> Attempt {
        guard now >= waitsUntil else { return .tooSoon(until: waitsUntil) }
        guard code == vault.read() else {
            wrongCodes += 1
            guard wrongCodes >= Self.freeTries else { return .wrongCode }
            waitsUntil = now.addingTimeInterval(Self.wait)
            return .tooSoon(until: waitsUntil)
        }
        wrongCodes = 0
        isOpen = true
        update()
        return .opened
    }

    func lockAgain() {
        guard isOpen else { return }
        isOpen = false
        update()
    }

    /// Only while the folders are open. False when it could not be saved.
    func changeCode(to code: String) -> Bool { isOpen && Self.isValid(code) && vault.write(code) }

    /// The source is gone, and its folders with it. Whoever adds it again has its login, which is the way back
    /// from a forgotten code.
    func forget(sourceId: String) { drop { $0.sourceId == sourceId } }

    private func drop(_ isDropped: (ChannelFolder) -> Bool) {
        guard folders.contains(where: isDropped) else { return }
        folders = folders.filter { !isDropped($0) }
        if folders.isEmpty {
            _ = vault.write(nil)
            isOpen = false
        }
        save()
    }

    private func save() {
        defaults.set(SyncMerge.encode(folders.sorted { ($0.sourceId, $0.title) < ($1.sourceId, $1.title) }), forKey: Self.storageKey)
        update()
    }

    /// Without a code (a device restored without its Keychain) nothing could open the folders, so none is hidden.
    private func update() {
        let new = isOpen || folders.isEmpty || vault.read() == nil ? [] : folders
        if new != hidden { hidden = new }
    }
}

nonisolated extension Set<ChannelFolder> {
    func holds(_ channel: UnifiedChannel) -> Bool {
        guard !isEmpty, let title = LiveGroupOrder.trimmed(channel.groupTitle) else { return false }
        return contains(ChannelFolder(sourceId: channel.sourceId, title: title))
    }
}
