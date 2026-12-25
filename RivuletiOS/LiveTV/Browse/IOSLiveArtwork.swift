// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The picture of what a channel shows: the programme's wide art, else the channel's logo over a soft field.
/// Its parent sets the size.
struct IOSLiveArtwork: View {
    let channel: UnifiedChannel?
    let program: UnifiedProgram?
    /// What to show when the guide has no picture, such as a recording's.
    let fallback: URL?
    let maxPixelSize: Int
    /// Off where a ring already shows the logo.
    let showsLogo: Bool
    @State private var wideArt: URL?

    init(channel: UnifiedChannel?, program: UnifiedProgram?, fallback: URL? = nil, maxPixelSize: Int = 640, showsLogo: Bool = true) {
        self.channel = channel
        self.program = program
        self.fallback = fallback
        self.maxPixelSize = maxPixelSize
        self.showsLogo = showsLogo
        _wideArt = State(initialValue: EPGImageClassifier.shared.wideArt(for: program))
    }

    var body: some View {
        Group {
            if let art = wideArt ?? fallback {
                IOSPlexImage(url: art, maxPixelSize: maxPixelSize)
            } else {
                logoField
            }
        }
        .modifier(IOSLiveWideArt(program: program, url: $wideArt))
        .accessibilityHidden(true)
    }

    private var logoField: some View {
        ZStack {
            AppTheme.surface
            // A few pixels stretched over the field: the colors of the picture, without the cost of a blur.
            IOSPlexImage(url: program?.posterURL ?? program?.iconURL ?? channel?.logoURL, maxPixelSize: 6)
                .saturation(1.3)
                .opacity(0.6)
            Color.black.opacity(0.25)
            if showsLogo { logo }
        }
        .clipped()
    }

    @ViewBuilder
    private var logo: some View {
        if let url = channel?.logoURL {
            IOSLiveLogo(url: url)
                .environment(\.colorScheme, .dark)
                .padding(.horizontal, 36)
                .padding(.vertical, 30)
        } else {
            Text(verbatim: channel?.plainName ?? "")
                .font(.headline)
                .foregroundStyle(AppTheme.text)
                .multilineTextAlignment(.center)
                .padding()
        }
    }
}
