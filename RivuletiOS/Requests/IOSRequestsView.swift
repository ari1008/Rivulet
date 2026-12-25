// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Opens Requests on a search. A value, not a view: a page pushed as a view breaks the value links it holds.
struct IOSRequestSearch: Hashable {
    let query: String
}

/// Seerr's page: search for a title to request, your requests and how far each has come, then Seerr's own lists.
/// A Library list row and an iPad sidebar tab, shown while a Seerr server is signed in.
struct IOSRequestsView: View {
    /// Only a tab root shows the avatar; the page beside the Library list does not.
    var showsAccount = false
    private let session = SeerrSession.shared
    private let ideas = RequestIdeas.shared
    private var feed: SeerrFeed { session.feed }
    @State private var query: String
    @State private var results: [SeerrTitle] = []
    /// The text `results` answers, so an empty answer is told from one still on its way.
    @State private var answered = ""
    @State private var searchFailure: String?
    @State private var failure: String?

    init(showsAccount: Bool = false, query: String = "") {
        self.showsAccount = showsAccount
        _query = State(initialValue: query)
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        // The first person's server is known, and whoever is here has no account on it yet.
        if session.isSignedIn { requests } else { IOSSeerrAccountView() }
    }

    private var requests: some View {
        Group {
            if trimmedQuery.isEmpty { page } else { searchResults }
        }
        .pageTitle(String(localized: "Requests"), display: .automatic)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Movies and TV Shows to Request")
        .toolbar {
            if showsAccount { IOSAccountToolbarItem() }
        }
        .navigationDestination(for: SeerrTitle.self) { IOSRequestTitleView(title: $0) }
        .task(id: session.account) { await feed.load(session) }
        .task(id: session.revision) { await feed.reloadRequests(session) }
        .task(id: MDBListAccount.shared.apiKey) { await ideas.load(MDBListAccount.shared.client) }
        .task(id: trimmedQuery) { await search() }
        .alert("Couldn't Cancel Request", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    @ViewBuilder private var page: some View {
        if let error = feed.failure, feed.rows.isEmpty || error == .signedOut {
            IOSPlexErrorView(title: "Couldn't Load Requests", message: error.localizedDescription) { await feed.load(session) }
        } else if !feed.hasLoaded {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if !feed.requested.isEmpty {
                        IOSShelfRow(kind: .poster, items: feed.requested) {
                            IOSPlexShelfHeader(title: String(localized: "Your Requests"))
                        } tile: { requested, width in
                            NavigationLink(value: requested.title) {
                                IOSRequestPoster(title: requested.title, status: requested.request.availability, width: width)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if requested.request.canCancel {
                                    Button("Cancel Request", systemImage: "xmark.circle", role: .destructive) {
                                        cancel(requested.request)
                                    }
                                }
                            }
                        }
                    }
                    ForEach(ideas.rows) { row in
                        IOSShelfRow(kind: .poster, items: row.titles) {
                            IOSPlexShelfHeader(title: row.list.title)
                        } tile: { title, width in
                            IOSIdeaTile(title: title, revision: session.revision, width: width)
                        }
                    }
                    if let failure = ideas.failure {
                        Label { Text(verbatim: "MDBList: \(failure.localizedDescription)") } icon: { Image(systemName: "exclamationmark.triangle") }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, IOSShelfGeometry.leading)
                    }
                    ForEach(feed.rows) { row in
                        IOSShelfRow(kind: .poster, items: row.titles) {
                            IOSPlexShelfHeader(title: row.shelf.title)
                        } tile: { title, width in
                            tile(title, width: width)
                        }
                    }
                }
                .padding(.vertical, 16)
            }
            .refreshable { await feed.load(session) }
        }
    }

    @ViewBuilder private var searchResults: some View {
        if let searchFailure {
            ContentUnavailableView("Couldn’t Search", systemImage: "exclamationmark.triangle", description: Text(searchFailure))
        } else if !results.isEmpty {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12, alignment: .top)], spacing: 18) {
                    ForEach(results) { tile($0, width: nil) }
                }
                .padding(IOSShelfGeometry.leading)
            }
        } else if answered == trimmedQuery {
            ContentUnavailableView.search(text: trimmedQuery)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func tile(_ title: SeerrTitle, width: CGFloat?) -> some View {
        NavigationLink(value: title) { IOSRequestPoster(title: title, status: title.availability, width: width) }
            .buttonStyle(.plain)
    }

    private func search() async {
        let text = trimmedQuery
        searchFailure = nil
        guard !text.isEmpty, let client = session.client else {
            results = []
            answered = ""
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        do {
            let page = try await client.search(text)
            guard !Task.isCancelled else { return }
            results = page.titles
            answered = text
        } catch {
            // A newer keystroke cancelled this one and owns the page now.
            if Task.isCancelled || isCancellationError(error) { return }
            searchFailure = error.localizedDescription
        }
    }

    private func cancel(_ request: SeerrRequest) {
        Task {
            do { try await session.cancel(request) } catch { failure = error.localizedDescription }
        }
    }
}

/// An idea from MDBList, which knows only its name: Seerr gives its poster and where it stands once the tile shows.
private struct IOSIdeaTile: View {
    @State private var title: SeerrTitle
    let revision: Int
    let width: CGFloat

    init(title: SeerrTitle, revision: Int, width: CGFloat) {
        _title = State(initialValue: title)
        self.revision = revision
        self.width = width
    }

    var body: some View {
        NavigationLink(value: title) { IOSRequestPoster(title: title, status: title.availability, width: width) }
            .buttonStyle(.plain)
            .task(id: revision) {
                if let found = try? await SeerrSession.shared.client?.title(title.id) { title = found }
            }
    }
}

/// A poster with where the title stands. `width` nil fills a grid column.
struct IOSRequestPoster: View {
    let title: SeerrTitle
    let status: SeerrAvailability
    let width: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            IOSPlexImage(url: title.posterURL)
                .modifier(TileSize(width: width, ratio: 2 / 3))
                .overlay(alignment: .topTrailing) {
                    if let symbol = status.symbol {
                        Image(systemName: symbol)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(status.tint, in: .circle)
                            .padding(6)
                    }
                }
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                .tileHover(cornerRadius: 10)
            Text(verbatim: title.title).font(.footnote.weight(.semibold)).lineLimit(1)
            if let caption = status.label ?? title.year {
                Text(verbatim: caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.title)
        .accessibilityValue(status.label ?? "")
    }
}

extension SeerrAvailability {
    var tint: Color {
        switch self {
        case .notRequested, .processing: .indigo
        case .waitingForApproval: .orange
        case .partiallyAvailable, .available: .green
        case .declined, .failed, .blocked: .red
        }
    }
}
