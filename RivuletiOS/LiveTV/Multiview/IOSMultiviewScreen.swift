// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// The tiles, laid out to fill the window. A tap gives a tile the sound, a double tap makes it
/// big, and touching and holding shows the rest.
struct IOSMultiviewScreen: View {
    @ObservedObject var multiview: IOSMultiview
    @ObservedObject var controller: IOSPlaybackController
    /// Kept here so the list opens with its matches the second time.
    @StateObject private var sports = SportsHub()
    @State private var showsControls = true
    @State private var activity = 0
    @State private var picking: Picking?
    @State private var sheetCount = 0
    /// Added once the list is gone: an alert cannot open over a sheet that is closing.
    @State private var picked: UnifiedChannel?

    private enum Picking: Identifiable {
        case add
        case replace(UUID)
        var id: String { if case .replace(let id) = self { id.uuidString } else { "add" } }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
                .onTapGesture { withAnimation { showsControls.toggle() }; activity += 1 }
            VStack(spacing: 0) {
                // The bar keeps its place while hidden, so the pictures never jump.
                bar.opacity(showsControls ? 1 : 0).allowsHitTesting(showsControls)
                pictures
            }
            .padding(8)
        }
        .preferredColorScheme(.dark)
        // Shown under the list, or the two undo each other's layout without end (see `IOSPlayerChrome`).
        .statusBarHidden(sheetCount == 0)
        .persistentSystemOverlays(showsControls ? .automatic : .hidden)
        .task(id: activity) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, multiview.tiles.count > 1 { withAnimation { showsControls = false } }
        }
        .onAppear { if multiview.asksForChannel { picking = .add } }
        .sheet(item: $picking, onDismiss: addPicked) { picking in
            IOSLiveChannelPicker(playing: multiview.channelIds, sports: sports) { channel in pick(channel, for: picking) }
                .coversPlayer($sheetCount)
        }
        .alert(StreamShortage.title, isPresented: Binding(get: { multiview.shortage != nil }, set: { if !$0 { multiview.shortage = nil } }),
               presenting: multiview.shortage) { shortage in
            Button("Add Anyway") { Task { await multiview.add(shortage.channel, evenIfShort: true) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
    }

    private func pick(_ channel: UnifiedChannel, for picking: Picking) {
        switch picking {
        case .add: picked = channel
        case .replace(let id):
            guard !multiview.channelIds.contains(channel.id) else { return }
            multiview.tiles.first { $0.id == id }?.session.switchChannel(to: channel)
        }
    }

    private func addPicked() {
        guard let channel = picked else { return }
        picked = nil
        Task { await multiview.add(channel) }
    }

    // MARK: Pictures

    @ViewBuilder
    private var pictures: some View {
        if multiview.tiles.isEmpty {
            ContentUnavailableView {
                Label("Multiview", systemImage: "rectangle.split.2x2")
            } description: {
                Text("Watch up to four channels at once.")
            } actions: {
                Button("Add a Channel") { picking = .add }.buttonStyle(.glassProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { proxy in
                let main = multiview.tiles.firstIndex { $0.id == multiview.mainId }
                let frames = MultiviewLayout.frames(count: multiview.tiles.count, main: main,
                                                    in: CGRect(origin: .zero, size: proxy.size), gap: 8)
                ForEach(Array(zip(multiview.tiles, frames)), id: \.0.id) { tile, frame in
                    view(of: tile)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
            .animation(.smooth, value: multiview.mainId)
            .animation(.smooth, value: multiview.tiles.map(\.id))
        }
    }

    private func view(of tile: IOSMultiview.Tile) -> some View {
        let isMain = tile.id == multiview.mainId
        let sharesSource = multiview.tiles.contains { $0.id != tile.id && $0.session.channel.sourceId == tile.session.channel.sourceId }
        return IOSMultiviewTileView(session: tile.session, player: tile.session.player, surface: tile.surface,
                                    isAudible: tile.id == multiview.audibleId, showsCaption: showsControls, sharesSource: sharesSource)
            .onTapGesture(count: 2) { multiview.enlarge(isMain ? nil : tile.id) }
            .onTapGesture {
                multiview.listen(to: tile.id)
                withAnimation { showsControls = true }
                activity += 1
            }
            .contextMenu {
                Button("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") { controller.watchFullScreen(tile.id) }
                if multiview.tiles.count > 1 {
                    if isMain {
                        Button("Same Size", systemImage: "rectangle.split.2x2") { multiview.enlarge(nil) }
                    } else {
                        Button("Make Bigger", systemImage: "rectangle.inset.filled") { multiview.enlarge(tile.id) }
                    }
                }
                Button("Change Channel", systemImage: "list.bullet") { picking = .replace(tile.id) }
                Button("Remove", systemImage: "xmark", role: .destructive) { multiview.remove(tile.id) }
            }
            .accessibilityAddTraits(tile.id == multiview.audibleId ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Bar

    private var bar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                button("Close", systemImage: "xmark", action: controller.close)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if multiview.mainId != nil {
                    button("Same Size", systemImage: "rectangle.split.2x2") { multiview.enlarge(nil) }
                }
                if multiview.canAdd { button("Add a Channel", systemImage: "plus") { picking = .add } }
            }
        }
        .padding(.bottom, 8)
    }

    private func button(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button { action(); activity += 1 } label: {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .tint(.white)
        .accessibilityLabel(title)
    }
}

/// One channel: its picture, what is on, and what is wrong when nothing shows.
private struct IOSMultiviewTileView: View {
    @ObservedObject var session: IOSLivePlayback
    @ObservedObject var player: AetherPlayer
    let surface: UIView
    let isAudible: Bool
    let showsCaption: Bool
    let sharesSource: Bool

    var body: some View {
        IOSPlayerSurface(surface: surface)
            .allowsHitTesting(false)
            .overlay { state }
            .overlay(alignment: .bottomLeading) { if showsCaption || session.switchNotice != nil { caption } }
            .clipShape(.rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.white, lineWidth: isAudible && showsCaption ? 3 : 0)
            }
            .contentShape(.rect(cornerRadius: 12))
            .accessibilityElement(children: failure == nil ? .ignore : .contain)
            .accessibilityLabel(session.channel.name)
            .accessibilityValue(isAudible ? "With Sound" : "Muted")
    }

    private var caption: some View {
        HStack(spacing: 8) {
            Image(systemName: isAudible ? "speaker.wave.2.fill" : "speaker.slash.fill")
            VStack(alignment: .leading) {
                Text(session.channel.name).fontWeight(.semibold)
                if let line = session.switchNotice ?? session.programme?.displayTitle { Text(line).opacity(0.8) }
            }
            .lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.6), in: .rect(cornerRadius: 10))
        .padding(8)
    }

    @ViewBuilder
    private var state: some View {
        if let failure {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).accessibilityHidden(true)
                Text(failure).font(.footnote)
                if sharesSource {
                    Text("Your provider may not allow more streams at once.").font(.footnote).foregroundStyle(.secondary)
                }
                Button("Try Again", action: session.retry).buttonStyle(.bordered).controlSize(.small)
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.fill.tertiary)
        } else if player.state == .idle || player.state == .loading || player.isBuffering {
            ProgressView().tint(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(player.state == .loading || player.state == .idle ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear))
        }
    }

    private var failure: String? {
        if let notice = session.notice { return notice }
        if case .failed(let message) = player.state { return message }
        return nil
    }
}
