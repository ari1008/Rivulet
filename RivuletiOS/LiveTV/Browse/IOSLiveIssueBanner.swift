// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// What did not load, with each source's reason, like tvOS. Dismissed per message.
struct IOSLiveIssueBanner: View {
    @ObservedObject private var store = LiveTVDataStore.shared
    @State private var dismissed = ""

    private var lines: [String] {
        let channels = store.channelsError.map { $0.components(separatedBy: "\n") } ?? []
        return channels + store.epgIssues.map { "\($0.sourceName): \($0.reason)" }
    }

    var body: some View {
        let lines = lines, key = lines.joined(separator: "\n")
        if !lines.isEmpty, key != dismissed {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.epgIssues.isEmpty ? "Some channels didn't load" : "Guide data unavailable")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.text)
                    ForEach(lines, id: \.self) { Text(verbatim: $0).font(.footnote).foregroundStyle(AppTheme.secondaryText) }
                }
                Spacer(minLength: 0)
                Button { withAnimation { dismissed = key } } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.secondaryText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Dismiss")
            }
            .padding(.leading, 12)
            .padding(.vertical, 6)
            .background(AppTheme.surface, in: .rect(cornerRadius: 14))
            .padding(.horizontal, IOSShelfGeometry.leading)
            .padding(.vertical, 6)
        }
    }
}
