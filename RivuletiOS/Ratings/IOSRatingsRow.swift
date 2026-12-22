// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Every review score of a title, side by side.
struct IOSRatingsRow: View {
    let ratings: [MediaRating]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ratings").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    ForEach(ratings, id: \.source) { rating in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: rating.badgeText + (rating.scale ?? "")).font(.title3.weight(.semibold))
                            Text(verbatim: rating.name).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}
