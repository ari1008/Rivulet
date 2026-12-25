// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Two or three choices side by side, the current one raised.
struct IOSSegments<Value: Hashable>: View {
    let values: [Value]
    let selection: Value
    let title: (Value) -> String
    let select: (Value) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                Button { select(value) } label: {
                    Text(verbatim: title(value))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(value == selection ? AppTheme.text : AppTheme.secondaryText)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(value == selection ? AppTheme.raisedSurface : .clear, in: .rect(cornerRadius: 9))
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(value == selection ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .background(AppTheme.surface, in: .rect(cornerRadius: 12))
    }
}
