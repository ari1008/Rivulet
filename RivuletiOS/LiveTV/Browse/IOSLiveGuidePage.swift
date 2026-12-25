// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The guide by time, of the page it was opened from.
struct IOSLiveGuidePage: View {
    @ObservedObject var model: LiveTVPageModel
    @ObservedObject private var store = LiveTVDataStore.shared
    @ObservedObject private var deviceRecorder = DeviceRecorder.shared
    @State private var jumpToken = 0

    var body: some View {
        IOSLiveActionHost(channels: model.current?.channels ?? []) { actions in
            if let page = model.current, !page.channels.isEmpty {
                guide(page, actions)
            } else if model.isCatchingUp {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No Channels", systemImage: "list.bullet")
            }
        }
        .background(AppTheme.background)
        .navigationTitle(IOSLiveScopeTitle.of(model.scope, lineup: model.lineup))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Now") { jumpToken += 1 }.accessibilityLabel("Jump to Now")
            }
        }
        // These pages have no guide of their own, and neither has an empty one.
        .onAppear {
            if [.whatsOn, .countries].contains(model.scope) || model.current?.channels.isEmpty == true { model.scope = .allChannels }
        }
    }

    private func guide(_ page: LiveTVPageModel.Page, _ actions: IOSLiveActions) -> some View {
        IOSLiveGuideView(
            channels: page.channels,
            epg: store.epg,
            loadedThrough: store.epgLoadedThrough,
            recordingIds: store.recordingProgramIds(in: store.epg).union(deviceRecorder.programIds(in: store.epg)),
            jumpToken: jumpToken,
            actions: IOSLiveGuideView.Actions(play: actions.play, details: actions.details) { LiveMenu.uiMenu(actions.menu($0, $1)) },
            headings: LiveTVPage.headings(of: page.sections)
        )
        // Another page starts from its top, at the current time.
        .id(page.scope)
        .ignoresSafeArea(edges: .bottom)
    }
}

enum IOSLiveScopeTitle {
    @MainActor
    static func of(_ scope: LiveTVScope, lineup: CountryLineup?) -> String {
        switch scope {
        case .mine: String(localized: "My Channels")
        case .whatsOn: String(localized: "What's On")
        case .allChannels: String(localized: "All Channels")
        case .countries: String(localized: "All Countries")
        case .country(let id): lineup?.countries.first { $0.id == id }?.title ?? CountryLineup.name(of: id)
        case .list(let id): ChannelListStore.shared.list(id)?.name ?? ""
        case .folder(let folder): folder.title
        }
    }
}
