// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

extension View {
    /// Asks for a channel's new name, or gives it the provider's back.
    func channelNaming(_ channel: Binding<UnifiedChannel?>) -> some View {
        modifier(IOSChannelNamingAlert(channel: channel))
    }
}

private struct IOSChannelNamingAlert: ViewModifier {
    @Binding var channel: UnifiedChannel?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: channel) { if let channel { name = channel.name } }
            .alert("Rename Channel", isPresented: .init(get: { channel != nil }, set: { if !$0 { channel = nil } }), presenting: channel) { channel in
                TextField(channel.providerName, text: $name)
                Button("Cancel", role: .cancel) {}
                if channel.isRenamed {
                    Button("Use Original Name") { rename(channel, to: channel.providerName) }
                }
                Button("Save") { rename(channel, to: name) }
            } message: { channel in
                if channel.isRenamed { Text(verbatim: channel.providerName) }
            }
    }

    private func rename(_ channel: UnifiedChannel, to name: String) {
        ChannelNameStore.shared.rename(channel, to: name)
    }
}
