// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The Chromecast button beside AirPlay, there once a device is found: sends what plays to the TV, or brings it back.
/// The player looks for devices while it is open.
struct IOSCastButton: View {
    @ObservedObject private var browser = CastBrowser.shared
    @ObservedObject private var cast = IOSPlaybackController.shared.cast
    private let controller = IOSPlaybackController.shared

    var body: some View {
        Group {
            if let device = cast.device {
                Menu {
                    Section("Playing on \(device.name)") {
                        Button("Continue on This Device", systemImage: "arrow.down.left.and.arrow.up.right") {
                            controller.continueHere()
                        }
                        Button("Stop", systemImage: "stop.fill", role: .destructive, action: controller.close)
                    }
                } label: {
                    label(isActive: true)
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityValue(device.name)
            } else if controller.session?.canCast == true, !browser.devices.isEmpty {
                Menu {
                    Section("Play On") {
                        ForEach(browser.devices) { device in
                            Button(device.name, systemImage: "tv") { controller.castCurrent(to: device) }
                        }
                    }
                } label: {
                    label(isActive: false)
                }
                .glassEffect(.regular.interactive(), in: .circle)
            }
        }
        .accessibilityLabel("Chromecast")
    }

    private func label(isActive: Bool) -> some View {
        Image(systemName: "tv.badge.wifi")
            .symbolVariant(isActive ? .fill : .none)
            .font(.body.weight(.semibold))
            .frame(width: 44, height: 44)
    }
}
