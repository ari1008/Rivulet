// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// What the last title pages showed, so that one opened again is whole on its first frame while its server is
/// asked again behind it. Forgotten whenever the answer could belong to someone else, or a watch state changed.
final class TitleMemory {
    struct Page {
        var detail: MediaItemDetail
        var seasons: [MediaItem] = []
        var seasonKey: MediaItemRef?
        /// The picked season's episodes, once they were all read.
        var listing: SeasonListing?
        var related: [MediaItem] = []
    }

    static let shared = TitleMemory()

    /// A page is kept only under the generation it was read in, or one still open would bring back what was forgotten.
    private(set) var generation = 0
    private var pages: [MediaItemRef: Page] = [:]
    /// The oldest first.
    private var order: [MediaItemRef] = []
    private let limit: Int

    init(limit: Int = 30) { self.limit = limit }

    func page(_ ref: MediaItemRef) -> Page? { pages[ref] }

    func keep(_ page: Page, for ref: MediaItemRef, readIn generation: Int) {
        guard generation == self.generation else { return }
        order.removeAll { $0 == ref }
        order.append(ref)
        pages[ref] = page
        if order.count > limit { pages[order.removeFirst()] = nil }
    }

    func forget() {
        generation += 1
        pages = [:]
        order = []
    }
}
