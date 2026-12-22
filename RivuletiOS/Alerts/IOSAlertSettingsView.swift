// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Which alerts to send, and what they are about to say.
struct IOSAlertSettingsView: View {
    @ObservedObject private var alerts = IOSAlertCenter.shared
    @ObservedObject private var releases = ReleaseWatch.shared
    @AppStorage(IOSAlertCenter.sportKey) private var wantsSport = true
    @AppStorage(IOSAlertCenter.releasesKey) private var wantsReleases = true
    @AppStorage(IOSLiveScores.teamsKey) private var wantsLiveScores = true
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            if !alerts.isAllowed {
                Section {
                    Text("Notifications are off for Rivulet, so no alert can arrive.")
                    Button("Open Settings") { openURL(URL(string: UIApplication.openNotificationSettingsURLString)!) }
                }
            }
            Section {
                Toggle("Matches", isOn: $wantsSport)
            } footer: {
                Text("Ten minutes before a team or competition you follow is on a channel in French or English.")
            }
            Section {
                Toggle("My Teams’ Scores on Lock Screen", isOn: $wantsLiveScores)
            } footer: {
                Text("Appears when you open Rivulet during a match of a team you follow. Not while scores are hidden.")
            }
            Section {
                Toggle("New Seasons and Sequels", isOn: $wantsReleases)
            } footer: {
                Text("When a movie or show in your favorites gets a sequel or a new season, and on the day it comes out.")
            }
            if wantsSport, !alerts.sportAlerts.isEmpty {
                Section("Next Matches") {
                    ForEach(alerts.sportAlerts) { alert in
                        row(alert.title, "\(alert.date.addingTimeInterval(SportAlerts.lead).formatted(.dateTime.weekday(.wide))) · \(alert.body)")
                    }
                }
            }
            if wantsReleases, !releases.coming.isEmpty {
                Section("Coming Soon") {
                    ForEach(releases.coming) { release in
                        row(release.title, release.date?.formatted(date: .long, time: .omitted) ?? String(localized: "Announced. No date yet."))
                    }
                }
            }
        }
        .navigationTitle("Alerts")
        .navigationBarTitleDisplayMode(.inline)
        .task { await alerts.readPermission() }
        .onChange(of: wantsSport) { alerts.refresh() }
        .onChange(of: wantsReleases) { alerts.refresh() }
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
