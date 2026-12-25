// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// A word over a picture: "Live" and "REC" in red, a time in black.
struct IOSLivePill: View {
    enum Style { case red, glass }
    let text: String
    let dot: Bool
    let style: Style

    var body: some View {
        HStack(spacing: 4) {
            if dot {
                Circle()
                    .fill(style == .red ? Color.white : Color.red)
                    .frame(width: 6, height: 6)
            }
            Text(text)
        }
        .font(.caption.weight(.bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(style == .red ? AppTheme.live : .black.opacity(0.55))
        }
        .accessibilityHidden(true)
    }
}
