// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The player's online subtitles: every source in one list, the person's language first and the likeliest to be in sync on top.
struct IOSOnlineSubtitlesPane: View {
    @ObservedObject var finder: OnlineSubtitleFinder
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Online Subtitles")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                    ToolbarItem(placement: .primaryAction) { languageMenu }
                }
        }
        .presentationDetents([.medium, .large])
        .task { await finder.start() }
        .alert("Couldn't Open Subtitles", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        if finder.phase != .done {
            ProgressView("Searching for Subtitles…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !finder.hasSources {
            ContentUnavailableView {
                Label("No Subtitle Service", systemImage: "captions.bubble")
            } description: {
                Text("Movies need at least one account, and each account adds more subtitles.")
            } actions: {
                NavigationLink("Add a Service") { IOSSubtitleAccountsView() }
            }
        } else {
            List {
                if finder.results.isEmpty {
                    ContentUnavailableView("No Subtitles Found", systemImage: "captions.bubble")
                        .listRowSeparator(.hidden)
                }
                ForEach(finder.languages, id: \.self) { language in
                    let rows = finder.results.filter { $0.subtitle.language == language }
                    if !rows.isEmpty {
                        Section(SubtitleLanguageName.display(language)) {
                            ForEach(rows) { row($0) }
                        }
                    }
                }
                footer
            }
            .listStyle(.plain)
            .disabled(finder.downloading != nil)
        }
    }

    private func row(_ item: RankedSubtitle) -> some View {
        Button { take(item) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.release ?? item.subtitle.source.name).lineLimit(2)
                    Text(detail(item)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if finder.downloading == item.id {
                    ProgressView()
                } else if finder.installed == item.id {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                } else if item.match <= .sameRelease {
                    Image(systemName: "checkmark.seal").foregroundStyle(.green)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(finder.installed == item.id ? .isSelected : [])
    }

    private func detail(_ item: RankedSubtitle) -> String {
        [item.match.label, item.sources.map(\.name).joined(separator: ", "),
         item.subtitle.isHearingImpaired ? "SDH" : nil,
         item.subtitle.isForced ? String(localized: "Forced") : nil,
         item.subtitle.isMachineMade ? String(localized: "Machine translation") : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var footer: some View {
        if !finder.problems.isEmpty {
            Section("Unavailable") {
                ForEach(finder.problems.sorted { $0.key.rawValue < $1.key.rawValue }, id: \.key) { kind, error in
                    LabeledContent {
                        Text(error.localizedDescription).multilineTextAlignment(.trailing)
                    } label: {
                        Text(verbatim: kind.name)
                    }
                }
                Button("Try Again") { Task { await finder.retry() } }
            }
        }
        Section {
            NavigationLink("Subtitle Services") { IOSSubtitleAccountsView() }
        } footer: {
            // OpenSubtitles asks for this line and this link wherever its subtitles are searched.
            if finder.results.contains(where: { $0.sources.contains(.openSubtitles) }) {
                Link("Subtitles provided by OpenSubtitles.com", destination: SubtitleSourceKind.openSubtitles.website)
                    .font(.footnote)
            }
        }
    }

    private var languageMenu: some View {
        Menu {
            Picker("Language", selection: Binding(
                get: { finder.languages.first ?? "en" },
                set: { language in Task { await finder.change(to: language) } }
            )) {
                ForEach(choices, id: \.self) { Text(verbatim: SubtitleLanguageName.display($0)).tag($0) }
            }
        } label: {
            Label("Language", systemImage: "globe")
        }
    }

    private var choices: [String] {
        Set(SubtitleLanguageName.common + finder.languages)
            .sorted { SubtitleLanguageName.display($0).localizedCompare(SubtitleLanguageName.display($1)) == .orderedAscending }
    }

    private func take(_ item: RankedSubtitle) {
        Task {
            switch await finder.take(item) {
            case .installed: dismiss()
            case .failed(let error): failure = error.localizedDescription
            case .nothingLeft: break
            }
        }
    }
}
