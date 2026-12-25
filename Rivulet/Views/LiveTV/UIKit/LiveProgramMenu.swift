// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

//
//  LiveProgramMenu.swift
//  Rivulet
//
//  The long-press menu for a programme in the guide (issue #318): what the
//  programme is (title, time, channel, description) and what can be done with
//  it — watch the channel, favourite it, record the airing or the series,
//  cancel a recording. Built on the canonical tile menu, so it looks and behaves like
//  every other long-press menu in the app.
//

import UIKit

@MainActor
enum LiveProgramMenu {

    /// Present the menu for `program` on `channel` over `presenter`.
    /// `program` is nil for a row with no guide data; the menu then offers
    /// only what the channel itself supports. `onMultiview` adds "Watch in
    /// Multiview" where the host has a multiview to open. `onReplay` plays a programme the
    /// channel kept; without it the replay opens over `presenter`.
    static func present(
        program: UnifiedProgram?,
        channel: UnifiedChannel,
        from presenter: UIViewController,
        sourceFrame: CGRect? = nil,
        onWatch: @escaping (UnifiedChannel) -> Void,
        onMultiview: ((UnifiedChannel) -> Void)? = nil,
        onReplay: ((ChannelReplay) -> Void)? = nil
    ) {
        let playReplay = onReplay ?? { ReplayPlayerViewController.present($0, from: topmost(from: presenter)) }
        Task { @MainActor in
            let sections = await makeSections(program: program, channel: channel,
                                              presenter: presenter, onWatch: onWatch,
                                              onMultiview: onMultiview, onReplay: playReplay)
            let popup = TileMenuPopupViewController(
                sections: sections,
                sourceFrame: sourceFrame,
                header: header(program: program, channel: channel)
            )
            topmost(from: presenter).present(popup, animated: false)
        }
    }

    // MARK: - Content

    private static func header(program: UnifiedProgram?, channel: UnifiedChannel) -> TileMenuHeader {
        let channelLine = [channel.channelNumber.map(String.init), channel.name]
            .compactMap { $0 }
            .joined(separator: " · ")
        guard let program, !program.id.contains(":placeholder:") else {
            return TileMenuHeader(title: channel.name, detail: channelLine)
        }
        let time = Date.FormatStyle.dateTime.hour().minute()
        var detailParts = [
            "\(program.startTime.formatted(time)) – \(program.endTime.formatted(time))",
            channelLine,
        ]
        if let episode = program.episodeNumber, !episode.isEmpty { detailParts.append(episode) }
        if let year = program.year { detailParts.append(String(year)) }
        if let rating = program.contentRating, !rating.isEmpty { detailParts.append(rating) }

        var title = program.title
        if let subtitle = program.subtitle, !subtitle.isEmpty, subtitle != program.title {
            title += " — \(subtitle)"
        }
        return TileMenuHeader(title: title, detail: detailParts.joined(separator: " · "),
                              summary: program.description)
    }

    private static func makeSections(
        program: UnifiedProgram?,
        channel: UnifiedChannel,
        presenter: UIViewController,
        onWatch: @escaping (UnifiedChannel) -> Void,
        onMultiview: ((UnifiedChannel) -> Void)?,
        onReplay: @escaping (ChannelReplay) -> Void
    ) async -> [[TileMenuAction]] {
        let store = LiveTVDataStore.shared
        var watch: [TileMenuAction] = []
        var record: [TileMenuAction] = []

        let airingNow = program.map { $0.startTime <= Date() && $0.endTime > Date() } ?? true
        watch.append(TileMenuAction(
            title: airingNow ? "Watch Now" : "Watch \(channel.name)",
            systemImage: "play.fill"
        ) { onWatch(channel) })
        if let onMultiview, airingNow, store.allowsMultiview {
            watch.append(TileMenuAction(title: "Watch in Multiview", systemImage: "rectangle.split.2x2") {
                onMultiview(channel)
            })
        }
        watch += replays(program: program, channel: channel, airingNow: airingNow, presenter: presenter, onReplay: onReplay)
        let isFavorite = store.isFavorite(channel)
        watch.append(TileMenuAction(
            title: isFavorite ? "Remove from Favorites" : "Add to Favorites",
            systemImage: isFavorite ? "star.slash" : "star"
        ) { store.toggleFavorite(channel) })
        let lists = ChannelListStore.shared
        for list in lists.lists {
            let holdsChannel = list.channelIds.contains(channel.id)
            watch.append(TileMenuAction(
                title: holdsChannel ? "Remove from “\(list.name)”" : "Add to “\(list.name)”",
                systemImage: holdsChannel ? "minus.circle" : "plus.circle"
            ) { lists.toggle(channel.id, in: list.id) })
        }
        watch.append(TileMenuAction(title: "New List…", systemImage: "text.badge.plus") {
            ChannelListMenu.makeList(with: channel, from: topmost(from: presenter))
        })

        // The guide fills a channel it knows nothing about with placeholders.
        let program = program.flatMap { $0.id.contains(":placeholder:") ? nil : $0 }
        if store.canRecord(program, on: channel) {
            if let recording = store.activeRecording(for: program, on: channel) {
                record.append(TileMenuAction(
                    title: recording.status == .recording ? "Stop Recording" : "Cancel Recording",
                    systemImage: "stop.circle",
                    destructive: true
                ) {
                    run(on: presenter) { try await store.cancel(recording) }
                })
                if recording.ruleIsSeries {
                    record.append(TileMenuAction(
                        title: "Cancel Series",
                        systemImage: "square.stack.3d.up.slash",
                        destructive: true
                    ) {
                        run(on: presenter) { try await store.cancelSeries(of: recording) }
                    })
                }
            } else if program == nil || store.recordsElsewhere(channel) {
                // Asked once picked: the recorder may be off, and the menu does not wait for it.
                record.append(TileMenuAction(verbatim: store.recordTitle(for: channel) + "…", systemImage: "record.circle") {
                    offerRecording(program, on: channel, from: presenter)
                })
            } else if let program, let options = try? await store.recordOptions(for: program, on: channel) {
                for option in options {
                    record.append(TileMenuAction(
                        verbatim: option.title,
                        systemImage: option.scope == .series ? "square.stack.3d.up" : "record.circle"
                    ) {
                        run(on: presenter) { try await store.record(option, program: program, on: channel) }
                    })
                }
            }
        }
        return [watch, record]
    }

    /// What the channel's archive still holds: this programme, and a list of the ones before.
    private static func replays(program: UnifiedProgram?, channel: UnifiedChannel, airingNow: Bool,
                                presenter: UIViewController, onReplay: @escaping (ChannelReplay) -> Void) -> [TileMenuAction] {
        var actions: [TileMenuAction] = []
        if let replay = program.flatMap({ ChannelReplay(program: $0, on: channel) }) {
            actions.append(TileMenuAction(title: airingNow ? "Watch from the Start" : "Watch Again",
                                          systemImage: "backward.end.fill") { onReplay(replay) })
        }
        let earlier = LiveTVDataStore.shared.endedPrograms(on: channel)
        if !earlier.isEmpty {
            actions.append(TileMenuAction(title: "Earlier Programs", systemImage: "clock.arrow.circlepath") {
                presentEarlier(earlier, on: channel, from: presenter, onReplay: onReplay)
            })
        }
        return actions
    }

    private static func presentEarlier(_ programs: [UnifiedProgram], on channel: UnifiedChannel,
                                       from presenter: UIViewController, onReplay: @escaping (ChannelReplay) -> Void) {
        let rows = programs.compactMap { program in
            ChannelReplay(program: program, on: channel).map { replay in
                TileMenuAction(verbatim: "\(program.startTime.formatted(.dateTime.hour().minute())) · \(replay.title)",
                               systemImage: "play.fill") { onReplay(replay) }
            }
        }
        let popup = TileMenuPopupViewController(
            sections: [rows],
            header: TileMenuHeader(title: String(localized: "Earlier Programs"), detail: ChannelName.title(of: channel.name)))
        topmost(from: presenter).present(popup, animated: false)
    }

    /// The ways to record, once the recorder has given them, with what the recording gets in the way of.
    private static func offerRecording(_ program: UnifiedProgram?, on channel: UnifiedChannel, from presenter: UIViewController) {
        run(on: presenter) {
            let store = LiveTVDataStore.shared
            let options = try await store.recordOptions(for: program, on: channel)
            let notice = await store.recordingNotice(for: program, on: channel, isPlaying: false)
            let alert = UIAlertController(title: String(localized: "Record \(program?.title ?? channel.name)"),
                                          message: notice, preferredStyle: .alert)
            for option in options {
                alert.addAction(UIAlertAction(title: option.title, style: .default) { _ in
                    run(on: presenter) { try await store.record(option, program: program, on: channel) }
                })
            }
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            topmost(from: presenter).present(alert, animated: true)
        }
    }

    /// Runs a DVR change after the menu has closed, and says so if it failed.
    /// Success needs no message: the guide marks the programme.
    private static func run(on presenter: UIViewController, _ change: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do {
                try await change()
            } catch {
                let alert = UIAlertController(
                    title: String(localized: "Recording Didn't Change"),
                    message: error.localizedDescription,
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                topmost(from: presenter).present(alert, animated: true)
            }
        }
    }

    private static func topmost(from presenter: UIViewController) -> UIViewController {
        var top = presenter
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    /// The app's topmost view controller, for callers that live in SwiftUI.
    static func topViewController() -> UIViewController? {
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first,
              let root = (scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first)?.rootViewController
        else { return nil }
        return topmost(from: root)
    }
}
