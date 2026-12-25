// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// A list sized by the server's total and filled a page at a time, in any order,
/// so a grid lays out its full length before every page has arrived.
struct PagedSlots<Item> {
    /// One entry per item; nil until its page arrives. Only the pages that arrived take memory: an IPTV
    /// subscription lists 200,000 films.
    struct Slots: RandomAccessCollection {
        fileprivate var pages: [Int: [Item]] = [:]
        fileprivate var pageSize = 1
        fileprivate(set) var endIndex = 0
        var startIndex: Int { 0 }

        subscript(index: Int) -> Item? {
            let page = pages[index / pageSize] ?? [], offset = index % pageSize
            return offset < page.count ? page[offset] : nil
        }
    }

    let pageSize: Int
    /// Empty until the first page.
    private(set) var slots = Slots()
    /// Starts of pages fetched or in flight.
    private var claimed = Set<Int>()

    init(pageSize: Int) {
        self.pageSize = pageSize
        slots.pageSize = pageSize
    }

    /// A list already whole.
    init(items: [Item]) {
        self.init(pageSize: Swift.max(items.count, 1))
        fill(items, at: 0, total: items.count)
    }

    var claimedPages: [Int] { claimed.sorted() }

    /// The start of the page holding `index`, when nothing has fetched it yet.
    func unclaimedPage(containing index: Int) -> Int? {
        guard index >= 0 else { return nil }
        let start = index / pageSize * pageSize
        return claimed.contains(start) ? nil : start
    }

    mutating func claim(_ start: Int) {
        claimed.insert(start)
    }

    /// Lets a failed page be fetched again.
    mutating func release(_ start: Int) {
        claimed.remove(start)
    }

    /// Stores a page and resizes to `total`. A short page that falls before the
    /// total means the server's count overstated, so the list ends there.
    mutating func fill(_ items: [Item], at start: Int, total: Int?) {
        var count = total ?? start + items.count
        if items.count < pageSize, start + items.count < count { count = start + items.count }
        slots.endIndex = count
        slots.pages[start / pageSize] = Array(items.prefix(Swift.max(0, count - start)))
        slots.pages = slots.pages.filter { $0.key * pageSize < count }
    }
}
