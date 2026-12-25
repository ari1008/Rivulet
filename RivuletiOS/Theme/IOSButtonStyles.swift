// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The one main action of a page: black on white.
struct IOSProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IOSBlockButton(configuration: configuration, fill: AppTheme.prominent, text: AppTheme.onProminent)
    }
}

/// The actions beside it.
struct IOSRaisedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IOSBlockButton(configuration: configuration, fill: AppTheme.raisedSurface, text: AppTheme.text)
    }
}

private struct IOSBlockButton: View {
    let configuration: ButtonStyleConfiguration
    let fill: Color
    let text: Color
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(text)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(fill, in: .rect(cornerRadius: 12))
            .contentShape(.rect(cornerRadius: 12))
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == IOSProminentButtonStyle {
    static var appProminent: Self { Self() }
}

extension ButtonStyle where Self == IOSRaisedButtonStyle {
    static var appRaised: Self { Self() }
}
