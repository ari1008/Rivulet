// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Narrows the guide to the channels typed. It takes the keyboard as it appears.
struct IOSGuideSearchField: View {
    @Binding var query: String
    let close: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.secondaryText).accessibilityHidden(true)
                TextField("Channels", text: $query)
                    .focused($isFocused)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(AppTheme.surface, in: .capsule)
            Button("Cancel", action: close).foregroundStyle(AppTheme.text).frame(minHeight: 44)
        }
        .padding(.horizontal, IOSShelfGeometry.leading)
        .padding(.vertical, 4)
        .onAppear { isFocused = true }
    }
}
