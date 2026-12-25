// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// Movie, show, season or episode page: art under a transparent bar, what to do with the title,
/// where it plays from, its episodes, then related rows.
struct IOSPlexDetailView: View {
    let item: MediaItem
    @EnvironmentObject private var browse: BrowseStore
    @StateObject private var sources = IOSTitleSources()

    @State private var detail: MediaItemDetail?
    @State private var seasons: [MediaItem] = []
    @State private var seasonKey: MediaItemRef?
    @State private var episodes: [MediaItem] = []
    @State private var episodesSeasonKey: MediaItemRef?
    /// The picked season's answer: what Play starts, and why, when it has no episode.
    @State private var listing: SeasonListing?
    @State private var episodesFailed = false
    /// The picked season's own extras, shown with the show's.
    /// Review scores the server lacks.
    @State private var scores: [MediaRating] = []
    @State private var seasonExtras: [MediaItemDetail.Extra] = []
    @State private var related: [MediaItem] = []
    @State private var error: String?
    @State private var loadedRevision: Int?
    @State private var summaryExpanded = false
    /// `TitleMemory`'s generation when the page was read; nil until it is.
    @State private var readIn: Int?

    private var shown: MediaItem { detail?.item ?? item }

    /// A season opens its show: only the season picker shows one season.
    init(item: MediaItem) {
        self.item = item.seasonShow ?? item
        guard let page = TitleMemory.shared.page(self.item.ref) else { return }
        _detail = State(initialValue: page.detail)
        _seasons = State(initialValue: page.seasons)
        _seasonKey = State(initialValue: page.seasonKey)
        _listing = State(initialValue: page.listing)
        _episodes = State(initialValue: page.listing?.episodes ?? [])
        _episodesSeasonKey = State(initialValue: page.listing == nil ? nil : page.seasonKey)
        _related = State(initialValue: page.related)
    }
    private var isSeries: Bool { shown.kind == .show || shown.kind == .season }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    IOSDetailHeader(item: shown, facts: facts,
                                    size: CGSize(width: proxy.size.width, height: proxy.size.height + proxy.safeAreaInsets.top))
                    if detail == nil, let error {
                        IOSPlexErrorView(title: "Couldn't Load", message: error) { await load() }
                    } else {
                        about.padding(.horizontal, IOSShelfGeometry.leading)
                        VStack(alignment: .leading, spacing: 28) { sections }.padding(.top, 8)
                    }
                }
                .padding(.bottom, 32)
            }
            .ignoresSafeArea(edges: .top)
            .refreshable { await load() }
        }
        // The page is dark in both modes, like the header art it continues.
        .background(AppTheme.background)
        .environment(\.colorScheme, .dark)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationTitle(shown.showTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .task(id: browse.watchStateRevision) {
            guard loadedRevision != browse.watchStateRevision else { return }
            await load()
        }
        .onDisappear(perform: remember)
        .task(id: seasonKey) { await loadEpisodes() }
        .task(id: seasonKey) { await loadSeasonExtras() }
        .task(id: [detail?.item.ref, playTarget?.ref]) {
            await sources.load(detail, playTarget: playTarget, libraries: browse.libraries)
        }
        .task(id: detail?.item.ref) {
            scores = []
            if let detail { scores = await RatingsClient.shared.ratings(for: detail) }
        }
    }

    /// "2024 · 2 seasons · Mystery · 12 · 4K"
    private var facts: [String] {
        let date: String? = shown.kind == .episode
            ? shown.releaseDate.flatMap(IOSPlexInformationSection.formattedDate)
            : shown.year.map(String.init)
        let length = isSeries ? (seasons.isEmpty ? nil : String(localized: "\(seasons.count) seasons")) : shown.runtimeText
        let genre = detail?.genres.first ?? shown.genres?.first
        let score = detail.flatMap { MediaRating.detailRating(in: $0.adding(ratings: scores).ratings) }.map { "\($0.name) \($0.badgeText)" }
        return [date, length, genre, detail?.contentRating ?? shown.contentRating, sources.definition, score]
            .compactMap(\.self).filter { !$0.isEmpty }
    }

    /// The title's actions, summary and source.
    @ViewBuilder
    private var about: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(AppTheme.secondaryText)
        }
        IOSDetailMainActions(item: shown, playTarget: playTarget, season: currentSeason, isLoading: detail == nil && error == nil,
                             nothingToPlay: isSeries && playTarget == nil && listing?.episodes.isEmpty == true && episodesSeasonKey == seasonKey)
        if let episode = playTarget.flatMap({
            EpisodePicker.episodeDescription(for: $0, overview: nil, on: shown.kind)
        }) {
            summaryView(episode.body, prefix: episode.prefix)
        } else if let summary = shown.overview, !summary.isEmpty {
            summaryView(summary)
        }
        IOSDetailQuickActions(item: shown, detail: detail)
        if IOSPlaybackGate.canPlay(shown.ref) {
            IOSDetailSourceRow(sources: sources).frame(maxWidth: 620)
        }
    }

    @ViewBuilder
    private var sections: some View {
        // A catalog title (TMDB) has no seasons of its own to list.
        if isSeries, !item.isMetadataOnly {
            IOSDetailEpisodes(show: shown, seasons: seasons, seasonKey: $seasonKey, content: episodesContent, nextUpID: nextUpID) {
                Task { await loadEpisodes(force: true) }
            }
        }
        IOSPlexExtrasRow(detail: detail?.adding(extras: seasonExtras))
        if !related.isEmpty {
            IOSPlexRail(title: String(localized: "More Like This"), kind: .poster, items: related) {
                IOSPlexPosterCard(item: $0, width: $1)
            }
        }
        IOSPlexCastRow(item: shown, detail: detail)
        IOSPlexInformationSection(item: shown, detail: detail?.adding(ratings: scores)).padding(.horizontal, IOSShelfGeometry.leading)
    }

    private func summaryView(_ summary: String, prefix: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AttributedString(boldPrefix: prefix.map { $0 + " " } ?? "", summary))
                .font(.body)
                .lineLimit(summaryExpanded ? nil : 3)
            if summary.count > 160 {
                Button(summaryExpanded ? "Less" : "More") {
                    withAnimation(.easeInOut(duration: 0.2)) { summaryExpanded.toggle() }
                }
                .font(.subheadline.bold())
            }
        }
        .frame(maxWidth: 760, alignment: .leading)
    }

    // MARK: - Episodes

    private var currentSeason: MediaItem? { seasons.first { $0.ref == seasonKey } }

    /// Highlighted only when there is something left to watch in this season.
    private var nextUpID: MediaItemRef? {
        if let next = detail?.nextEpisode, episodes.contains(where: { $0.id == next.id }) {
            return next.id
        }
        return (episodes.first(where: \.isInProgress) ?? episodes.first(where: { !$0.countsAsWatched }))?.id
    }

    private var episodesContent: IOSDetailEpisodes.Content {
        guard episodesSeasonKey == seasonKey, let listing else { return episodesFailed ? .failed : .loading }
        return .listed(episodes, lacksFiles: listing.lacksFiles)
    }

    // MARK: - Play target

    /// Movies and episodes play themselves; a show plays On Deck, then the
    /// next episode of the loaded season.
    private var playTarget: MediaItem? {
        if shown.isPlayable { return shown }
        if shown.kind == .show, let next = detail?.nextEpisode { return next }
        guard episodesSeasonKey != nil else { return nil }
        return MediaItem.nextUp(in: episodes) ?? listing?.elsewhere
    }

    // MARK: - Loading

    private func remember() {
        guard let detail, let readIn else { return }
        TitleMemory.shared.keep(.init(detail: detail, seasons: seasons, seasonKey: seasonKey,
                                      listing: episodesSeasonKey == seasonKey ? listing : nil, related: related),
                                for: item.ref, readIn: readIn)
    }

    private func load() async {
        let generation = TitleMemory.shared.generation
        do {
            // A title on no server, from a catalog (TMDB), is that catalog's detail alone, as on tvOS.
            if browse.provider(for: item.ref.providerID) == nil,
               let source = MetadataSourceRegistry.shared.source(for: item.ref.providerID) {
                // TMDB answers every failure, a cancelled request included, with "not found".
                guard let loaded = try? await source.itemDetail(item.ref) else {
                    if !Task.isCancelled { error = String(localized: "Try again in a moment.") }
                    return
                }
                detail = loaded
                error = nil
                loadedRevision = browse.watchStateRevision
                return
            }
            let provider = try browse.provider(for: item.ref)
            // A show's seasons are asked for beside it, not after.
            async let children = item.kind == .show ? provider.children(of: item.ref) : []
            let loaded = try await provider.fullDetail(for: item.ref)
            detail = loaded
            browse.catalog.replace(loaded.item)
            error = nil
            switch loaded.item.kind {
            case .show:
                seasons = try await children.filter { $0.kind == .season }.sortedByNumber()
                let keep = seasons.contains { $0.ref == seasonKey }
                await selectSeason(keep ? seasonKey : initialSeasonKey(show: loaded))
            case .season:
                seasons = [loaded.item]
                await selectSeason(loaded.item.ref)
            default:
                break
            }
            loadedRevision = browse.watchStateRevision
            readIn = generation
            if related.isEmpty, loaded.item.kind == .movie || loaded.item.kind == .show {
                related = (try? await provider.moreLikeThis(for: loaded.item.ref, kind: loaded.item.kind)) ?? []
            }
        } catch let error where isCancellationError(error) {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Selecting a new season loads it through `.task(id: seasonKey)`; the
    /// same season reloads here so watch state repaints.
    private func selectSeason(_ key: MediaItemRef?) async {
        if key == seasonKey {
            await loadEpisodes(force: true)
        } else {
            seasonKey = key
        }
    }

    /// The next episode's season, else the first season with unwatched
    /// episodes, else the first real season.
    private func initialSeasonKey(show: MediaItemDetail) -> MediaItemRef? {
        if let key = show.nextEpisode?.parentRef, seasons.contains(where: { $0.ref == key }) {
            return key
        }
        let real = seasons.filter { ($0.seasonNumber ?? 0) > 0 }
        return (real.first { !$0.countsAsWatched } ?? real.first ?? seasons.first)?.ref
    }

    private func loadEpisodes(force: Bool = false) async {
        guard let key = seasonKey, force || episodesSeasonKey != key,
              let season = seasons.first(where: { $0.ref == key }) else { return }
        episodesFailed = false
        do {
            let provider = try browse.provider(for: season.ref)
            let listed = try await provider.children(of: season.ref).sortedByNumber()
            // What the season has shows at once; filling its gaps takes more requests.
            if !listed.isEmpty, episodesSeasonKey != key { show(SeasonListing(episodes: listed), for: key) }
            show(try await provider.completing(listed, of: season, in: shown.kind == .show ? shown.ref : season.parentRef), for: key)
        } catch let error where isCancellationError(error) {
        } catch {
            guard seasonKey == key else { return }
            episodesFailed = true
            self.error = error.localizedDescription
        }
    }

    private func show(_ listing: SeasonListing, for key: MediaItemRef) {
        guard seasonKey == key else { return }
        self.listing = listing
        error = nil
        // A deleted episode fades out of the list.
        let shrank = episodesSeasonKey == key && listing.episodes.count < episodes.count
        withAnimation(shrank ? .default : nil) { episodes = listing.episodes }
        episodesSeasonKey = key
    }

    private func loadSeasonExtras() async {
        seasonExtras = []
        guard shown.kind == .show, let key = seasonKey else { return }
        let loaded = try? await browse.provider(for: key).fullDetail(for: key).extras
        if seasonKey == key { seasonExtras = loaded ?? [] }
    }
}
