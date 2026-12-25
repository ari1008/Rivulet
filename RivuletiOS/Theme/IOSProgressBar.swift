// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// How far something has played, in red over a grey track.
struct IOSProgressBar: View {
    let fraction: Double

    var body: some View {
        Capsule().fill(AppTheme.progressTrack)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(AppTheme.progress).frame(width: proxy.size.width * min(max(fraction, 0), 1))
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
    }
}
