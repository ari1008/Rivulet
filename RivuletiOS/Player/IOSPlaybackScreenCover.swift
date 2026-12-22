// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Over the picture while a receiver has it, or has only the sound.
struct IOSPlaybackScreenCover: View {
    let screen: PlaybackScreen
    let showPictureOnReceiver: () -> Void

    var body: some View {
        switch screen {
        case .thisDevice:
            EmptyView()
        case .receiver(let name):
            VStack(spacing: 12) {
                Image(systemName: "tv").font(.system(size: 56, weight: .light))
                Text("Playing on \(name)").font(.title3.weight(.semibold))
            }
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            // Clear of the transport in the centre.
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 96)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
        case .soundOnly(let name, let canMove):
            VStack(spacing: 10) {
                Text(canMove ? "\(name) is playing the sound only." : "\(name) can't show this picture, only play its sound.")
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                if canMove {
                    Button("Show Picture on TV", systemImage: "tv", action: showPictureOnReceiver)
                        .buttonStyle(.glassProminent)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .padding(.horizontal, 24)
            .padding(.top, 72)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}
