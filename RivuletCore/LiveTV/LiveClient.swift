// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

//
//  The Live TV client logic both phone and desktop apps read: layout choice,
//  record offers, and the long-press menu rules (the tvOS LiveProgramMenu rules in HIG order).
//

import Combine
import Foundation

/// Same key and values as tvOS `liveTVLayout`.
enum LiveLayout: String, CaseIterable {
    case browse = "Browse"
    case guide = "Guide"

    static let storageKey = "liveTVLayout"

    var title: String { self == .browse ? String(localized: "What's On") : String(localized: "Guide") }
}

/// A programme the sheet describes. `program` is nil for a channel with no guide data.
struct LiveProgrammeSelection: Identifiable {
    let channel: UnifiedChannel
    let program: UnifiedProgram?
    var id: String { program?.id ?? channel.id }
}

extension UnifiedChannel {
    /// "7 · BBC One", or the name alone.
    var numberAndName: String {
        [channelNumber.map(String.init), name].compactMap { $0 }.joined(separator: " · ")
    }
}

extension UnifiedProgram {
    var timeRange: String {
        let style = Date.FormatStyle.dateTime.hour().minute()
        return String(localized: "\(startTime.formatted(style)) to \(endTime.formatted(style))")
    }
}

// MARK: - Recording

/// Record offers and recording changes, with the tvOS copy for failures.
/// Each presenting context (tab, sheet, player) owns one.
@MainActor
final class LiveRecorder: ObservableObject {
    struct Offer: Identifiable {
        let id = UUID()
        /// Nil records the channel from now on.
        let program: UnifiedProgram?
        let channel: UnifiedChannel
        let options: [LiveTVRecordOption]
        /// What the recording gets in the way of.
        var notice: String?
        /// The channel can also be recorded on this device, where the app does that.
        var allowsThisDevice = false

        var title: String { String(localized: "Record \(program?.displayTitle ?? channel.name)") }
    }

    struct Failure: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        /// What this device can record while the recorder doesn't answer.
        var forThisDevice: LiveProgrammeSelection?
    }

    @Published var offer: Offer?
    @Published var failure: Failure?
    @Published private(set) var isLoadingOptions = false

    /// This one belongs to a player, so a channel is playing.
    var isInPlayer = false

    private var store: LiveTVDataStore { .shared }

    /// Loads the ways to record `program` or, with nil, `channel` from now on, and asks which one.
    func offerRecording(_ program: UnifiedProgram?, on channel: UnifiedChannel) {
        isLoadingOptions = true
        Task {
            defer { isLoadingOptions = false }
            let isElsewhere = store.recordsElsewhere(channel)
            do {
                let options = try await store.recordOptions(for: program, on: channel)
                if options.isEmpty {
                    failure = Failure(title: String(localized: "Can't Record"), message: String(localized: "The server offered no way to record this programme."))
                } else {
                    let notice = await store.recordingNotice(for: program, on: channel,
                                                             isPlaying: isInPlayer || SubscriptionLine.shared.isTaken)
                    offer = Offer(program: program, channel: channel, options: options, notice: notice,
                                  allowsThisDevice: isElsewhere)
                }
            } catch {
                failure = Failure(title: String(localized: "Can't Record"), message: error.localizedDescription,
                                  forThisDevice: isElsewhere ? LiveProgrammeSelection(channel: channel, program: program) : nil)
            }
        }
    }

    func record(_ option: LiveTVRecordOption, offer: Offer) {
        run { try await LiveTVDataStore.shared.record(option, program: offer.program, on: offer.channel) }
    }

    func cancel(_ recording: LiveTVScheduledRecording) {
        run { try await LiveTVDataStore.shared.cancel(recording) }
    }

    func cancelSeries(of recording: LiveTVScheduledRecording) {
        run { try await LiveTVDataStore.shared.cancelSeries(of: recording) }
    }

    func delete(_ rule: LiveTVRecordingRule, then done: @escaping () -> Void = {}) {
        run({ try await LiveTVDataStore.shared.delete(rule) }, then: done)
    }

    private func run(_ change: @escaping () async throws -> Void, then done: @escaping () -> Void = {}) {
        Task {
            do {
                try await change()
                done()
            } catch {
                failure = Failure(title: String(localized: "Recording Didn't Change"), message: error.localizedDescription)
            }
        }
    }
}

/// One long-press menu entry. Built once, drawn as SwiftUI buttons or UIActions.
struct LiveMenuAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var isDestructive = false
    let perform: () -> Void
}

/// The tvOS `LiveProgramMenu` rules in HIG order: Watch, Record, Favorite.
@MainActor
enum LiveMenu {
    static func sections(
        channel: UnifiedChannel,
        program: UnifiedProgram?,
        recorder: LiveRecorder,
        watch: @escaping (UnifiedChannel) -> Void,
        details: ((LiveProgrammeSelection) -> Void)? = nil,
        addToList: ((UnifiedChannel) -> Void)? = nil,
        rename: ((UnifiedChannel) -> Void)? = nil,
        recordHere: ((UnifiedChannel, UnifiedProgram?) -> Void)? = nil,
        addToMultiview: ((UnifiedChannel) -> Void)? = nil
    ) -> [[LiveMenuAction]] {
        let store = LiveTVDataStore.shared
        let airingNow = program?.isCurrentlyAiring ?? true
        var watchGroup = [LiveMenuAction(
            id: "watch",
            title: airingNow ? String(localized: "Watch") : String(localized: "Watch \(channel.name)"),
            systemImage: "play.fill"
        ) { watch(channel) }]
        if let addToMultiview, airingNow, store.allowsMultiview {
            watchGroup.append(LiveMenuAction(id: "multiview", title: String(localized: "Watch in Multiview"),
                                             systemImage: "rectangle.split.2x2") { addToMultiview(channel) })
        }
        if let details, program != nil {
            watchGroup.append(LiveMenuAction(id: "details", title: String(localized: "Details"), systemImage: "info.circle") {
                details(LiveProgrammeSelection(channel: channel, program: program))
            })
        }

        var recordGroup: [LiveMenuAction] = []
        if store.canRecord(program, on: channel) {
            if let recording = store.activeRecording(for: program, on: channel) {
                recordGroup.append(LiveMenuAction(
                    id: "cancel",
                    title: recording.status == .recording ? String(localized: "Stop Recording") : String(localized: "Cancel Recording"),
                    systemImage: "stop.circle",
                    isDestructive: true
                ) { recorder.cancel(recording) })
                if recording.ruleIsSeries {
                    recordGroup.append(LiveMenuAction(
                        id: "series",
                        title: String(localized: "Cancel Series"),
                        systemImage: "square.stack.3d.up.slash",
                        isDestructive: true
                    ) { recorder.cancelSeries(of: recording) })
                }
            } else {
                recordGroup.append(LiveMenuAction(id: "record", title: store.recordsElsewhere(channel) ? String(localized: "Record on Dispatcharr…") : String(localized: "Record…"),
                                                  systemImage: "record.circle") {
                    recorder.offerRecording(program, on: channel)
                })
            }
        }

        if let recordHere, program.map({ $0.endTime > Date() }) ?? true {
            if let plan = program.flatMap(DeviceRecorder.shared.plan(for:)) {
                recordGroup.append(LiveMenuAction(
                    id: "cancelHere", title: String(localized: "Cancel Recording on This Device"),
                    systemImage: "stop.circle", isDestructive: true
                ) { DeviceRecorder.shared.cancel(plan) })
            } else {
                recordGroup.append(LiveMenuAction(id: "recordHere", title: String(localized: "Record on This Device…"),
                                                  systemImage: "record.circle") { recordHere(channel, program) })
            }
        }

        var favoriteGroup: [LiveMenuAction] = []
        let isFavorite = store.isFavorite(channel)
        favoriteGroup.append(LiveMenuAction(
            id: "favorite",
            title: isFavorite ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites"),
            systemImage: isFavorite ? "star.slash" : "star"
        ) { store.toggleFavorite(channel) })
        if let addToList {
            favoriteGroup.append(LiveMenuAction(id: "list", title: String(localized: "Add to List…"),
                                                systemImage: "text.badge.plus") { addToList(channel) })
        }
        if let rename {
            favoriteGroup.append(LiveMenuAction(id: "rename", title: String(localized: "Rename…"),
                                                systemImage: "character.cursor.ibeam") { rename(channel) })
        }
        return [watchGroup, recordGroup, favoriteGroup].filter { !$0.isEmpty }
    }
}
