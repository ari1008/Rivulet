// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The guide by time. It follows the whole store, so the page around it does not have to.
struct IOSTimeGuide: View {
    let page: LiveTVPageModel.Page
    let jumpToken: Int
    let actions: IOSLiveActions
    @ObservedObject private var store = LiveTVDataStore.shared
    @ObservedObject private var deviceRecorder = DeviceRecorder.shared

    var body: some View {
        IOSLiveGuideView(
            channels: page.channels,
            epg: store.epg,
            epgRevision: store.epgGeneration,
            loadedThrough: store.epgLoadedThrough,
            recordingIds: store.recordingProgramIds(in: store.epg).union(deviceRecorder.programIds(in: store.epg)),
            jumpToken: jumpToken,
            actions: IOSLiveGuideView.Actions(play: actions.play, details: actions.details) { LiveMenu.uiMenu(actions.menu($0, $1)) },
            headings: page.headings
        )
        .ignoresSafeArea(edges: .bottom)
    }
}
