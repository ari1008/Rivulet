// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The colors of the interface: black, white buttons, red for what is live or under way.
/// UIKit reads them with `UIColor(AppTheme.surface)`; the Apple TV pages through `AppColors`.
nonisolated enum AppTheme {
    static let background = Color(rgb: 0x0B0B0C)
    static let surface = Color(rgb: 0x1C1C1F)
    static let raisedSurface = Color(rgb: 0x303035)

    static let text = Color(rgb: 0xF5F5F5)
    static let secondaryText = Color(rgb: 0xABABB2)

    /// A primary button or a selected chip, and what is written on it.
    static let prominent = Color.white
    static let onProminent = Color(rgb: 0x0B0B0C)

    static let progress = Color(rgb: 0xFF4B3E)
    static let progressTrack = Color(rgb: 0x5A5A60)
    static let live = Color(rgb: 0xD42A1E)
}

private extension Color {
    nonisolated init(rgb: UInt32) {
        func part(_ shift: UInt32) -> Double { Double((rgb >> shift) & 0xFF) / 255 }
        self.init(.sRGB, red: part(16), green: part(8), blue: part(0))
    }
}
