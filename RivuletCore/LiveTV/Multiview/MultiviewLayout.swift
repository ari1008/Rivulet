// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import CoreGraphics

/// Where up to four 16:9 pictures go in any window, wide or tall, as large as they fit.
nonisolated enum MultiviewLayout {
    static let aspect: CGFloat = 16 / 9
    /// The part of the window the big picture takes, along its long side.
    private static let mainShare: CGFloat = 0.72

    /// One frame for each picture. `main` makes that one big, with the others in a strip beside or under it.
    static func frames(count: Int, main: Int? = nil, in area: CGRect, gap: CGFloat) -> [CGRect] {
        guard count > 0, area.width > 0, area.height > 0 else { return [] }
        if let main, count > 1, (0..<count).contains(main) { return focused(count: count, main: main, in: area, gap: gap) }
        return grid(count: count, in: area, gap: gap)
    }

    /// The number of columns that gives the largest pictures. A short last row is centered.
    private static func grid(count: Int, in area: CGRect, gap: CGFloat) -> [CGRect] {
        let sizes = (1...count).map { columns in
            (columns: columns, size: cell(columns: columns, rows: (count + columns - 1) / columns, in: area.size, gap: gap))
        }
        let best = sizes.max { $0.size.width < $1.size.width }!
        let rows = (count + best.columns - 1) / best.columns
        let height = CGFloat(rows) * best.size.height + CGFloat(rows - 1) * gap
        return (0..<count).map { index in
            let row = index / best.columns
            let inRow = min(best.columns, count - row * best.columns)
            let width = CGFloat(inRow) * best.size.width + CGFloat(inRow - 1) * gap
            return CGRect(x: area.midX - width / 2 + CGFloat(index % best.columns) * (best.size.width + gap),
                          y: area.midY - height / 2 + CGFloat(row) * (best.size.height + gap),
                          width: best.size.width, height: best.size.height)
        }
    }

    private static func focused(count: Int, main: Int, in area: CGRect, gap: CGFloat) -> [CGRect] {
        let isWide = area.width >= area.height
        var big = area, strip = area
        if isWide {
            big.size.width = (area.width - gap) * mainShare
            strip.origin.x = big.maxX + gap
            strip.size.width = area.maxX - strip.minX
        } else {
            big.size.height = min((area.height - gap) * mainShare, area.width / aspect)
            strip.origin.y = big.maxY + gap
            strip.size.height = area.maxY - strip.minY
        }
        var others = grid(count: count - 1, in: strip, gap: gap)
        others.insert(grid(count: 1, in: big, gap: gap)[0], at: main)
        return others
    }

    private static func cell(columns: Int, rows: Int, in size: CGSize, gap: CGFloat) -> CGSize {
        let width = (size.width - CGFloat(columns - 1) * gap) / CGFloat(columns)
        let height = (size.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
        let fitted = max(0, min(width, height * aspect))
        return CGSize(width: fitted, height: fitted / aspect)
    }
}
