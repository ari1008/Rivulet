// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Live TV tab root. Opens on the viewer's own channels: favorites, then the lists and
/// folders they pinned. The menu reaches everything else, beside the page on a wide
/// screen and in a sheet on a narrow one. The root supplies the NavigationStack.
struct IOSLiveTVView: View {
    /// Shows Sport on top of this page, in the same stack.
    let openSport: () -> Void
    @ObservedObject private var store = LiveTVDataStore.shared
    @ObservedObject private var lists = ChannelListStore.shared
    @ObservedObject private var locks = FolderLockStore.shared
    @ObservedObject private var adults = AdultLock.shared
    @ObservedObject private var deviceRecorder = DeviceRecorder.shared
    @EnvironmentObject private var playback: IOSPlaybackController
    @Environment(\.horizontalSizeClass) private var sizeClass
    @StateObject private var recorder = LiveRecorder()
    @StateObject private var catalogModel = ChannelCatalogModel()
    @StateObject private var countryModel = CountryLineupModel()
    @AppStorage("iosLiveTVMenuShown") private var showsSideMenu = true
    @State private var scope = LiveTVScope.mine
    @State private var showingMenuSheet = false
    @State private var selection: LiveProgrammeSelection?
    @State private var pendingPlay: UnifiedChannel?
    @State private var channelToList: UnifiedChannel?
    @State private var channelToRename: UnifiedChannel?
    @State private var recordingDraft: IOSRecordingDraft?
    @State private var showingAddSource = false
    @State private var jumpToken = 0
    @State private var dismissedIssues = ""

    private var catalog: ChannelCatalog { catalogModel.catalog }
    private var isWide: Bool { sizeClass == .regular }
    private var hasChannels: Bool { store.hasConfiguredSources && store.hasChannels }

    var body: some View {
        HStack(spacing: 0) {
            if hasChannels, isWide, showsSideMenu {
                IOSLiveTVMenu(scope: $scope, catalog: catalog, openSport: openSport)
                    .frame(width: 300)
                Divider().ignoresSafeArea()
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .navigationDestination(for: IOSLiveRoute.self) { _ in IOSLiveRecordingsView() }
        .sportDestinations()
        .sheet(item: $selection, onDismiss: playPending) { selection in
            IOSLiveProgrammeSheet(selection: selection) { pendingPlay = $0 }
        }
        .sheet(item: $channelToList) { IOSAddToListSheet(channel: $0) }
        .channelNaming($channelToRename)
        .deviceRecordingSheet($recordingDraft)
        .sheet(isPresented: $showingAddSource) { IOSLiveAddSourceSheet() }
        .sheet(isPresented: $showingMenuSheet) { menuSheet }
        .liveRecorder(recorder, recordHere: recordHere)
        .environmentObject(recorder)
        .onChange(of: lists.lists) { leaveDeletedList() }
        .onChange(of: locks.hidden) { leaveLockedFolder() }
        .onChange(of: adults.shield) { leaveLockedFolder() }
        .task(id: store.hasConfiguredSources) {
            guard store.hasConfiguredSources else { return }
            await store.elevatePreloadPriority()
            await store.refreshIfStale()
            await store.refreshScheduledRecordings()
        }
    }

    private var title: String {
        switch scope {
        case .mine: String(localized: "My Channels")
        case .whatsOn: String(localized: "What's On")
        case .allChannels: String(localized: "All Channels")
        case .countries: String(localized: "By Country")
        case .list(let id): lists.list(id)?.name ?? ""
        case .folder(let folder): folder.title
        }
    }

    // MARK: Menu

    private var menuSheet: some View {
        NavigationStack {
            IOSLiveTVMenu(scope: Binding(get: { scope }, set: { scope = $0; showingMenuSheet = false }), catalog: catalog) {
                showingMenuSheet = false
                openSport()
            }
                .navigationTitle("Live TV")
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func toggleMenu() {
        if isWide { withAnimation { showsSideMenu.toggle() } } else { showingMenuSheet = true }
    }

    private func leaveDeletedList() {
        if case .list(let id) = scope, lists.list(id) == nil { scope = .mine }
    }

    private func leaveLockedFolder() {
        if case .folder(let folder) = scope, locks.hidden.contains(folder) || adults.shield.hides([folder], isAdult: false) { scope = .mine }
    }

    // MARK: States

    @ViewBuilder
    private var content: some View {
        if !store.hasConfiguredSources {
            ContentUnavailableView {
                Label("Add a Live TV Source", systemImage: "play.tv")
            } description: {
                Text("Connect Plex Live TV, Dispatcharr, or a playlist from your provider.")
            } actions: {
                Button("Add Source") { showingAddSource = true }
                    .buttonStyle(.glassProminent)
            }
        } else if !store.hasChannels {
            ScrollView {
                Group {
                    if store.isLoadingChannels {
                        ProgressView()
                    } else {
                        ContentUnavailableView {
                            Label("No Channels", systemImage: "antenna.radiowaves.left.and.right.slash")
                        } description: {
                            Text(store.channelsError ?? String(localized: "Your Live TV sources returned no channels."))
                        } actions: {
                            Button("Try Again") { Task { await store.refreshChannels() } }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                .containerRelativeFrame([.horizontal, .vertical])
            }
            .refreshable { await reloadEverything() }
        } else if scope == .whatsOn {
            IOSLiveWhatsOnView(onWatch: play, onDetails: { selection = $0 }, onAddToList: { channelToList = $0 },
                               onRename: { channelToRename = $0 }, onRecordHere: recordHere) { banner }
                .refreshable { await reloadEverything() }
        } else if scope == .countries {
            IOSCountryChannelsView(model: countryModel, play: play, menu: menu) { banner }
                .refreshable { await reloadEverything() }
        } else {
            VStack(spacing: 0) {
                banner
                guidePage
            }
        }
    }

    // MARK: Guide

    private var sections: [ChannelSection] {
        LiveTVPage.sections(for: scope, catalog: catalog, favorites: store.favorites(in: catalog.channels),
                            lists: lists.lists, pins: lists.pins)
    }

    @ViewBuilder
    private var guidePage: some View {
        let sections = sections
        if sections.isEmpty {
            emptyPage
        } else {
            guide(sections)
                // Another page starts from its top, at the current time.
                .id(scope)
        }
    }

    @ViewBuilder
    private var emptyPage: some View {
        // The catalog follows the lineup a moment later, as when a locked folder opens.
        if catalog.channels.count != store.channels.count {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if scope == .mine {
            ContentUnavailableView {
                Label("No Favorites Yet", systemImage: "star")
            } description: {
                Text("Touch and hold a channel to add it to your favorites or to a list. Tap the star beside a folder to show it here.")
            } actions: {
                Button("Browse All Channels") { scope = .allChannels }
                    .buttonStyle(.glassProminent)
            }
        } else {
            ContentUnavailableView {
                Label("No Channels", systemImage: "list.bullet")
            } description: {
                Text("Touch and hold a channel, then choose Add to List.")
            }
        }
    }

    private func guide(_ sections: [ChannelSection]) -> some View {
        IOSLiveGuideView(
            channels: LiveTVPage.channels(of: sections),
            epg: store.epg,
            epgRevision: store.epgGeneration,
            loadedThrough: store.epgLoadedThrough,
            recordingIds: store.recordingProgramIds(in: store.epg).union(deviceRecorder.programIds(in: store.epg)),
            jumpToken: jumpToken,
            actions: IOSLiveGuideView.Actions(
                play: play,
                details: { selection = $0 },
                menu: { channel, program in
                    LiveMenu.uiMenu(menu(channel, program))
                }
            ),
            headings: LiveTVPage.headings(of: sections)
        )
        .ignoresSafeArea(edges: .bottom)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if hasChannels {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: toggleMenu) { Label("Channel Menu", systemImage: "list.bullet.indent") }
            }
            if scope != .whatsOn, scope != .countries {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { jumpToken += 1 } label: { Text("Now") }
                        .accessibilityLabel("Jump to Now")
                }
            }
        }
        if hasChannels || store.hasRecordingSources {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: IOSLiveRoute.recordings) {
                    Label("Recordings", systemImage: "recordingtape")
                }
            }
        }
        IOSAccountToolbarItem()
    }

    // MARK: Banner

    /// "Guide data unavailable" with each source's reason, like tvOS. Dismissed per message.
    @ViewBuilder
    private var banner: some View {
        let lines = issueLines
        let key = lines.joined(separator: "\n")
        if !lines.isEmpty, key != dismissedIssues {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.epgIssues.isEmpty ? "Some channels didn't load" : "Guide data unavailable")
                        .font(.subheadline.weight(.semibold))
                    ForEach(lines, id: \.self) { line in
                        Text(line).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation { dismissedIssues = key }
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .accessibilityLabel("Dismiss")
            }
            .padding(12)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
        }
    }

    private var issueLines: [String] {
        let epg = store.epgIssues.map { "\($0.sourceName): \($0.reason)" }
        let channels = store.channelsError.map { $0.components(separatedBy: "\n") } ?? []
        return channels + epg
    }

    // MARK: Actions

    private func play(_ channel: UnifiedChannel) {
        let country = scope == .countries ? countryModel.lineup?.stations(around: channel) : nil
        playback.playLive(channel, page: country ?? LiveTVPage.channels(of: sections))
    }

    private func menu(_ channel: UnifiedChannel, _ program: UnifiedProgram?) -> [[LiveMenuAction]] {
        LiveMenu.sections(
            channel: channel, program: program, recorder: recorder,
            watch: play, details: { selection = $0 }, addToList: { channelToList = $0 },
            rename: { channelToRename = $0 }, recordHere: recordHere,
            addToMultiview: playback.openMultiview
        )
    }

    private func recordHere(_ channel: UnifiedChannel, _ program: UnifiedProgram?) {
        recordingDraft = IOSRecordingDraft(channel: channel, program: program)
    }

    private func playPending() {
        guard let channel = pendingPlay else { return }
        pendingPlay = nil
        play(channel)
    }

    private func reloadEverything() async {
        await store.refreshChannels()
        await store.refreshGuides()
        await store.refreshScheduledRecordings()
    }
}
