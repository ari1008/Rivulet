// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Choices side by side, the current one in white. It scrolls to the current one.
struct IOSChipBar<Value: Hashable>: View {
    let values: [Value]
    let selection: Value
    let title: (Value) -> String
    let select: (Value) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(values, id: \.self) { value in
                        IOSChip(title: title(value), isSelected: value == selection) { select(value) }
                            .id(value)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, IOSShelfGeometry.leading, for: .scrollContent)
            .onChange(of: selection) { withAnimation { proxy.scrollTo(selection) } }
        }
    }
}

struct IOSChip: View {
    let title: String
    var isSelected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title)
                .lineLimit(1)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? AppTheme.onProminent : AppTheme.text)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(isSelected ? AppTheme.prominent : AppTheme.surface, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
