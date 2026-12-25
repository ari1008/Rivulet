// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Recording an IPTV subscription on a Dispatcharr server. The server opens a stream of the same subscription, and
/// many allow only one at a time: what is recorded and what is watched then get in each other's way.
extension LiveTVDataStore {

    /// For a channel with nothing in the guide: from now, for this long.
    static var durationOptions: [LiveTVRecordOption] {
        [30, 60, 120, 180].map { minutes in
            LiveTVRecordOption(id: "minutes-\(minutes)",
                               title: Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide)),
                               scope: .single, payload: String(minutes))
        }
    }

    /// Whether `channel` is recorded by a server other than the one it is watched from.
    func recordsElsewhere(_ channel: UnifiedChannel) -> Bool {
        guard let sharedRecorder, channel.xtreamStreamId != nil else { return false }
        return sharedRecorder.sourceId != channel.sourceId
    }

    /// The label of `channel`'s Record button.
    func recordTitle(for channel: UnifiedChannel) -> String {
        recordsElsewhere(channel) ? String(localized: "Record on Dispatcharr") : String(localized: "Record")
    }

    /// What to know before recording `program`, or `channel` from now on, over a subscription with one stream.
    func recordingNotice(for program: UnifiedProgram?, on channel: UnifiedChannel, isPlaying: Bool) async -> String? {
        guard recordsElsewhere(channel), await streamLimit(ofSource: channel.sourceId) == 1 else { return nil }
        let now = Date()
        let start = max(program?.startTime ?? now, now)
        let end = program?.endTime ?? now.addingTimeInterval(3 * 3600)
        var lines = [String(localized: "While this records, no other channel, film or series of this subscription can play.")]
        if isPlaying, start <= now {
            lines.append(String(localized: "It starts now: what is playing from this subscription will be cut, or has to be stopped."))
        }
        if let other = scheduledRecordings.first(where: {
            $0.isActive && $0.startTime < end && $0.endTime > start && uses($0, source: channel.sourceType, channel.sourceId)
        }) {
            let time = Date.FormatStyle.dateTime.hour().minute()
            lines.append(String(localized: "\(other.title) is also set to record, from \(other.startTime.formatted(time)) to \(other.endTime.formatted(time)). They can't both record at the same time."))
        }
        return lines.joined(separator: "\n\n")
    }

    /// The recording in progress that watching `channel` may stop. Known recordings answer at once when nothing is
    /// being made; otherwise the server gets a moment to say that it still is.
    func recordingAtRisk(watching channel: UnifiedChannel) async -> LiveTVScheduledRecording? {
        guard recordsElsewhere(channel) else { return nil }
        let asked = Date()
        let isRecent = asked.timeIntervalSince(recordingsCheckedAt) < 15
        if !isRecent { Task { await refreshScheduledRecordings() } }
        guard running(on: channel) != nil else { return nil }
        while !isRecent, recordingsCheckedAt < asked, Date().timeIntervalSince(asked) < 1.5, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let recording = running(on: channel), !recordingsPutAtRisk.contains(recording.id),
              await streamLimit(ofSource: channel.sourceId) == 1 else { return nil }
        return recording
    }

    /// Whether other devices have every stream of `channel`'s subscription. What this one holds does not count:
    /// a channel it just left, a recording or a download.
    func isTakenElsewhere(_ channel: UnifiedChannel) async -> Bool {
        let source = channel.sourceId, line = SubscriptionLine.shared
        guard !channel.sourceType.followsServer, !isPlayingHere(source), !line.isTaken,
              let use = await streamsInUse(ofSource: source) else { return false }
        let ours = DeviceRecorder.shared.runningSources.count { $0 == source } + (line.isLent() ? 1 : 0)
        return use.open - ours >= use.limit
    }

    /// Asks before `channel` puts a recording at risk, or cuts someone who is watching the same subscription elsewhere.
    /// False when the viewer would rather not.
    func mayStart(_ channel: UnifiedChannel, ask: (LiveStartQuestion) async -> Bool) async -> Bool {
        guard let recording = await recordingAtRisk(watching: channel) else {
            guard await isTakenElsewhere(channel) else { return true }
            let name = sources.first { $0.id == channel.sourceId }?.displayName ?? ""
            return await ask(LiveStartQuestion(cuttingOthersOn: name, watching: channel))
        }
        guard await ask(LiveStartQuestion(risking: recording, watching: channel)) else { return false }
        recordingsPutAtRisk.insert(recording.id)
        return true
    }

    private func running(on channel: UnifiedChannel) -> LiveTVScheduledRecording? {
        scheduledRecordings.first { $0.isRunning() && uses($0, source: channel.sourceType, channel.sourceId) }
    }

    /// Whether the shared recorder makes `recording` from this source. One whose channel isn't known may.
    private func uses(_ recording: LiveTVScheduledRecording, source type: LiveTVSourceType, _ sourceId: String) -> Bool {
        guard recording.sourceId == sharedRecorder?.sourceId else { return false }
        return recording.channelId?.hasPrefix(UnifiedChannel.makeId(sourceType: type, sourceId: sourceId, channelId: "")) ?? true
    }
}
