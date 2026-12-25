// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// A recording this device makes itself, once or on chosen weekdays.
nonisolated struct DeviceRecordingPlan: Codable, Hashable, Identifiable, Sendable {
    var id = UUID().uuidString
    let channelId: String
    let channelName: String
    var title: String
    /// The first airing. A repeating plan airs at the same time of day.
    var start: Date
    var minutes: Int
    /// Days it repeats on, as `Calendar` counts them (1 is Sunday). Empty: once.
    var weekdays: Set<Int> = []
    var startEarlyMinutes = 0
    var endLateMinutes = 0
    /// The start of a window already recorded, or ended early: it is not recorded again.
    var finishedWindow: Date?
    /// The channel whose archive it is fetched from once over: `channelId`, or a copy of it. Nil: recorded live.
    var archiveChannelId: String?

    /// The span recorded for an airing, margins included.
    func window(airingAt start: Date) -> DateInterval {
        DateInterval(start: start.addingTimeInterval(TimeInterval(-startEarlyMinutes * 60)),
                     end: start.addingTimeInterval(TimeInterval((minutes + endLateMinutes) * 60)))
    }

    /// The window that is open at `now`, else the next to open. Nil once a single recording is over.
    func window(openOrNextAt now: Date, calendar: Calendar = .current) -> DateInterval? {
        guard !weekdays.isEmpty else {
            let window = window(airingAt: start)
            return window.end > now ? window : nil
        }
        let time = calendar.dateComponents([.hour, .minute, .second], from: start)
        // Yesterday's airing may still be open; the same weekday comes back within seven days.
        return (-1...7).lazy.compactMap { offset -> DateInterval? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: max(now, start)),
                  weekdays.contains(calendar.component(.weekday, from: day)),
                  let airing = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day),
                  airing >= start else { return nil }
            let window = window(airingAt: airing)
            return window.end > now ? window : nil
        }.first
    }

    /// Whether this plan records `program`.
    func covers(_ program: UnifiedProgram, calendar: Calendar = .current) -> Bool {
        guard channelId == program.channelId,
              let window = window(openOrNextAt: program.startTime, calendar: calendar) else { return false }
        return window.start <= program.startTime.addingTimeInterval(60) && window.end >= program.endTime.addingTimeInterval(-60)
    }
}

/// A file this device recorded, is recording, or takes from the server that recorded it.
nonisolated struct DeviceRecording: Codable, Hashable, Identifiable, Sendable {
    enum Status: String, Codable, Sendable {
        case recording
        /// To be fetched from the channel's archive or from a server, or being fetched.
        case archiving
        case completed
        /// The viewer ended it early.
        case stopped
        /// Cut short: the app was suspended or closed before the end. What was recorded plays.
        case interrupted
        case failed
    }

    var id = UUID().uuidString
    let planId: String
    let channelName: String
    let title: String
    /// The window's scheduled start: which airing of the plan this is.
    let windowStart: Date
    let startedAt: Date
    var endedAt: Date?
    var status = Status.recording
    var bytes: Int64 = 0
    var problem: String?
    /// What to ask the archive for. Nil for a live recording.
    var archive: ArchiveRequest?
    /// The recording this is a copy of. Nil for one made here.
    var server: ServerRecording?

    /// Where a server's recording is. Its address and key are looked up at each start, never kept here.
    struct ServerRecording: Codable, Hashable, Sendable {
        let sourceId: String
        let recordingId: String
        /// The size of the whole file, as far as is known.
        var size: Int64?
    }

    struct ArchiveRequest: Codable, Hashable, Sendable {
        let channelId: String
        let end: Date
        var failures = 0
    }

    /// How much of a server's copy has arrived.
    var share: Double? {
        guard let size = server?.size, size > 0 else { return nil }
        return min(1, Double(bytes) / Double(size))
    }
    var canRetry: Bool { archive != nil || server != nil }
    var isPlayable: Bool { status != .recording && status != .archiving && bytes > 0 }
    var fileName: String { Self.fileName(id: id) }
    /// The id of a server's copy carries its extension: a download knows its file by the id alone.
    static func fileName(id: String) -> String { isServerCopy(id: id) ? id : "\(id).ts" }
    static func isServerCopy(id: String) -> Bool { id.hasSuffix(".mkv") }
}
