// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI
import UIKit

/// "Who's Watching?" over everything the app shows, sheets and player included: a window above each of the app's.
/// It comes at launch and after a time away (`PlexUserProfileManager.asksAfter`), or when someone switches.
@MainActor
final class IOSProfileGate {
    static let shared = IOSProfileGate()

    private var windows: [ObjectIdentifier: UIWindow] = [:]
    /// What the windows show; nil while the gate is open.
    private var question: Question?

    private struct Question {
        /// Asked by the person already here, who may change their mind.
        let canCancel: Bool
    }

    private var observers: [NSObjectProtocol] = []

    /// Before the first scene connects, so nothing of the last person's shows at launch.
    func start() {
        if shouldAsk { question = Question(canCancel: false) }
        observe(UIScene.willConnectNotification) { gate, scene in
            if gate.question != nil, let scene = scene as? UIWindowScene { gate.cover(scene) }
        }
        observe(UIScene.didDisconnectNotification) { gate, scene in
            if let scene = scene as? UIWindowScene { gate.windows[ObjectIdentifier(scene)] = nil }
        }
        observe(UIApplication.didEnterBackgroundNotification) { _, _ in PlexUserProfileManager.shared.noteLeftApp() }
        observe(UIApplication.willEnterForegroundNotification) { gate, _ in
            // Whoever watches on the TV or in Picture in Picture is still the one watching.
            if gate.shouldAsk, !IOSPlaybackController.shared.isPlayingSomewhere { gate.ask(canCancel: false) }
        }
    }

    private var shouldAsk: Bool { ViewerStore.shared.isShared && PlexUserProfileManager.shared.shouldAskWhoIsWatching() }

    private func observe(_ name: Notification.Name, _ act: @escaping @MainActor (IOSProfileGate, Any?) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            nonisolated(unsafe) let object = note.object
            MainActor.assumeIsolated { if let self { act(self, object) } }
        })
    }

    func ask(canCancel: Bool = true) {
        // A gate that can't be cancelled is not replaced by one that can.
        guard question == nil || !canCancel else { return }
        question = Question(canCancel: canCancel)
        windows = [:]
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { cover(scene) }
    }

    private func cover(_ scene: UIWindowScene) {
        guard let question else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = UIHostingController(rootView: IOSWhoIsWatchingView(canCancel: question.canCancel) { [weak self] in self?.open() })
        window.makeKeyAndVisible()
        windows[ObjectIdentifier(scene)] = window
    }

    private func open() {
        question = nil
        let leaving = Array(windows.values)
        windows = [:]
        UIView.animate(withDuration: 0.3) { leaving.forEach { $0.alpha = 0 } } completion: { _ in leaving.forEach { $0.isHidden = true } }
    }
}
