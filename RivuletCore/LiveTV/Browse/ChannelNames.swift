// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

nonisolated extension UnifiedChannel {
    /// The name without the marks a panel adds: "FR| TF1 FHD" is "TF1". A name the viewer chose stays whole.
    var plainName: String { isRenamed ? name : ChannelName.title(of: name) }
}

nonisolated extension Station {
    /// Its name in a list. A channel standing for itself says its quality, as the list may hold several copies.
    var listName: String {
        guard id == channel.id, !channel.isRenamed else { return name }
        return [channel.plainName, ChannelName(channel.name).quality?.label].compactMap(\.self).joined(separator: " ")
    }
}
