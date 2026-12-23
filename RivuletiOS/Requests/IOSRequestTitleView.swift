// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// A title in Seerr: what it is, where it stands, and Request. A show asks which seasons.
struct IOSRequestTitleView: View {
    private let id: SeerrTitle.ID
    private let session = SeerrSession.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The list's entry until the title page answers with its seasons and genres.
    @State private var title: SeerrTitle
    /// The title on one of your servers, once it has arrived there.
    @State private var copy: MediaItem?
    @EnvironmentObject private var browse: BrowseStore
    @State private var hasDetail = false
    @State private var ratings: [MediaRating] = []
    @State private var loadFailure: String?
    @State private var requestFailure: String?
    @State private var isRequesting = false
    @State private var choosingSeasons = false

    init(title: SeerrTitle) {
        id = title.id
        _title = State(initialValue: title)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                IOSPlexImage(url: title.backdropURL)
                    .frame(maxWidth: .infinity)
                    .frame(height: sizeClass == .regular ? 400 : 200)
                    .clipShape(.rect(cornerRadius: 16, style: .continuous))
                HStack(alignment: .top, spacing: 20) {
                    IOSPlexImage(url: title.posterURL)
                        .frame(width: 120, height: 180)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 10) {
                        Text(verbatim: title.title).font(.title.bold())
                        if !title.facts.isEmpty {
                            Text(verbatim: title.facts).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let label = title.availability.label, let symbol = title.availability.symbol {
                            Label(label, systemImage: symbol)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(title.availability.tint)
                        }
                        watchButton
                        requestButton
                    }
                }
                if let loadFailure {
                    Label(loadFailure, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
                }
                if let overview = title.overview, !overview.isEmpty {
                    Text(verbatim: overview).frame(maxWidth: 760, alignment: .leading)
                }
                if !ratings.isEmpty { IOSRatingsRow(ratings: ratings) }
            }
            .padding(IOSShelfGeometry.leading)
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await load()
            await findCopy()
        }
        .task(id: session.revision) { await load() }
        .task(id: browse.providerOrder) { await findCopy() }
        .task { ratings = await RatingsClient.shared.ratings(type: id.type == .movie ? "movie" : "show", tmdbID: "\(id.tmdbID)") }
        .sheet(isPresented: $choosingSeasons) {
            IOSSeasonRequestSheet(title: title) { request(seasons: $0) }
        }
        .alert("Couldn't Request", isPresented: Binding(get: { requestFailure != nil }, set: { if !$0 { requestFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(requestFailure ?? "")
        }
    }

    @ViewBuilder private var watchButton: some View {
        if let copy {
            NavigationLink(value: copy) {
                Label("Watch on \(MediaProviderRegistry.shared.provider(for: copy.ref.providerID)?.displayName ?? "")",
                      systemImage: "play.fill")
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
    }

    @ViewBuilder private var requestButton: some View {
        // Only the title page knows the seasons, so the button waits for it.
        if hasDetail, title.canRequest {
            Button {
                if id.type == .tv { choosingSeasons = true } else { request() }
            } label: {
                Label(title.availability == .notRequested ? "Request" : "Request More Seasons", systemImage: "plus")
                    .opacity(isRequesting ? 0 : 1)
                    .overlay { if isRequesting { ProgressView() } }
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(isRequesting)
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            title = try await client.title(id)
            hasDetail = true
            loadFailure = nil
        } catch {
            if !isCancellationError(error) { loadFailure = error.localizedDescription }
        }
    }

    private func findCopy() async {
        let found = await title.copy(on: browse.allProviders, isShown: browse.isShownOnHome)
        if !Task.isCancelled { copy = found }
    }

    private func request(seasons: [Int] = []) {
        isRequesting = true
        Task {
            defer { isRequesting = false }
            do { try await session.request(id, seasons: seasons) } catch { requestFailure = error.localizedDescription }
        }
    }
}

/// The seasons to ask for, all of them checked at first.
private struct IOSSeasonRequestSheet: View {
    let title: SeerrTitle
    let request: ([Int]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<Int>

    init(title: SeerrTitle, request: @escaping ([Int]) -> Void) {
        self.title = title
        self.request = request
        _chosen = State(initialValue: Set(title.requestableSeasons.map(\.seasonNumber)))
    }

    var body: some View {
        NavigationStack {
            List(title.requestableSeasons) { season in
                Toggle(isOn: Binding(get: { chosen.contains(season.seasonNumber) }, set: { on in
                    if on { chosen.insert(season.seasonNumber) } else { chosen.remove(season.seasonNumber) }
                })) {
                    Text(verbatim: season.name ?? String(localized: "Season \(season.seasonNumber)"))
                    if let count = season.episodeCount { Text("\(count) episodes") }
                }
            }
            .navigationTitle(title.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Request") {
                        request(chosen.sorted())
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
