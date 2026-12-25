// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Joins a burst of changes into one save, `delay` after the first. Counting from the last one instead would put a save
/// off for as long as changes keep coming.
@MainActor
final class SoonSave {
    private let delay: Duration
    private var pending: (task: Task<Void, Never>, save: () async -> Void)?

    init(delay: Duration) { self.delay = delay }

    /// `save` reads what it keeps when it runs, so the changes made while it waits are in it.
    func ask(_ save: @escaping () async -> Void) {
        guard pending == nil else { return }
        let task = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.saveNow()
        }
        pending = (task, save)
    }

    /// Runs a save that waits, if any: the app may be closed before its time comes.
    func saveNow() async {
        guard let save = cancel() else { return }
        await save()
    }

    @discardableResult
    func cancel() -> (() async -> Void)? {
        defer { pending = nil }
        pending?.task.cancel()
        return pending?.save
    }
}
