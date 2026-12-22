// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// Only here for background download events; launch stays in `RivuletiOSApp.init`.
final class IOSAppDelegate: NSObject, UIApplicationDelegate {
    private static var pendingCompletions: [String: () -> Void] = [:]
    /// The sessions are created at launch, so their events can finish before the handler arrives.
    private static var finishedEarly: Set<String> = []

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        // Each `shared` recreates its session, which reattaches its tasks.
        switch identifier {
        case DownloadTransfer.sessionIdentifier: _ = DownloadTransfer.shared
        case ArchiveDownloads.sessionIdentifier: _ = DeviceRecorder.shared
        default: return completionHandler()
        }
        if Self.finishedEarly.remove(identifier) != nil {
            completionHandler()
        } else {
            Self.pendingCompletions[identifier] = completionHandler
        }
    }

    /// Hears from both sessions. Call before either is created.
    static func followBackgroundSessions() {
        DownloadHost.backgroundEventsFinished = { finishedEvents(of: DownloadTransfer.sessionIdentifier) }
        ArchiveDownloads.backgroundEventsFinished = { finishedEvents(of: ArchiveDownloads.sessionIdentifier) }
    }

    /// A session delivered every queued event.
    private static func finishedEvents(of identifier: String) {
        guard let completion = pendingCompletions.removeValue(forKey: identifier) else { return finishedEarly.formUnion([identifier]) }
        completion()
    }
}
