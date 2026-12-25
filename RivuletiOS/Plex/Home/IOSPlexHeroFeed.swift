// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// A hero carousel over a stack of rows: Home, a library's Recommended page, and Discover.
/// The caller applies `iosPlexHeroChrome` with the same `heroItems` so the bar steps aside for the hero.
struct IOSPlexHeroFeed<Above: View, Below: View>: View {
    let rows: [MediaHub]
    let heroItems: [MediaItem]
    var banners: [BrowseStore.FailedServer] = []
    let refresh: () async -> Void
    /// The hero's own lists (trending, watchlist) have arrived, so its first page will not change.
    var heroSettled = true
    /// Home's own cards under Continue Watching: Year in Review and the streaming services.
    var showsHomeCards = false
    /// Over everything on an iPhone, where the titles put forward are cards: Home's shortcuts.
    @ViewBuilder let above: Above
    /// Under the hub rows: Discover's own rows, which aren't hubs.
    @ViewBuilder let below: Below
    @EnvironmentObject private var browse: BrowseStore
    @Environment(\.displayScale) private var displayScale
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.launchHeroReady) private var launchHeroReady
    /// While the hero sits under the bar, the bar's scroll edge blur stays off.
    @State private var heroUnderBar = true
    @State private var heroSelection: MediaItemRef?
    /// Hero pages drawn so far, until the launch splash has been told.
    @State private var shownHeroPages: Set<MediaItemRef> = []
    @State private var toldLaunch = false
    @State private var openYearInReview: YearInReviewSession?
    @State private var yearInReviewOnHome: YearInReviewSession?
    @State private var collections: SmartCollections?

    var body: some View {
        let cards = sizeClass == .compact
        let hero = !heroItems.isEmpty && !cards
        GeometryReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    if cards {
                        above
                        if !heroItems.isEmpty {
                            IOSPlexFeaturedCards(items: heroItems, size: fullSize(proxy), selection: $heroSelection, onPageShown: reportsPage)
                        }
                    } else if hero {
                        // The scroll view keeps the top safe area (so pull to refresh sits below the bar);
                        // only the hero reaches up under it.
                        IOSPlexHomeHero(items: heroItems, size: fullSize(proxy), bleed: proxy.safeAreaInsets,
                                        selection: $heroSelection,
                                        onPageShown: reportsPage)
                            .padding(.top, -proxy.safeAreaInsets.top)
                    }
                    ForEach(banners) { IOSServerFailureBanner(failure: $0) }
                    if showsHomeCards, !rows.contains(where: { $0.id == browse.continueWatchingHub?.id }) {
                        homeCards
                    }
                    ForEach(rows) { hub in
                        if hub.id == FavoriteChannelsRow.identifier {
                            IOSFavoriteChannelsRow()
                        } else {
                            IOSPlexShelfView(hub: hub)
                        }
                        if showsHomeCards, hub.id == browse.continueWatchingHub?.id { homeCards }
                    }
                    below
                }
                .padding(.bottom, 24)
            }
            .onScrollGeometryChange(for: Bool.self) { scroll in
                scroll.contentOffset.y + scroll.contentInsets.top < IOSPlexHomeHero.height(for: fullSize(proxy)) - 120
            } action: { _, under in heroUnderBar = under }
            .scrollEdgeEffectHidden(hero && heroUnderBar, for: .top)
            .refreshable { await refresh() }
            .task(id: hero ? heroItems.map { "\($0.ref.providerID)|\($0.ref.itemID)" } + ["\(heroPageWidth(proxy))"] : []) {
                if hero { await prefetchHero(width: heroPageWidth(proxy)) }
            }
            // The launch splash leaves once the hero it reveals is drawn, not merely downloaded.
            .onChange(of: heroSettled && heroItems.first.map { shownHeroPages.contains($0.id) } == true, initial: true) { _, drawn in
                guard drawn, !toldLaunch else { return }
                toldLaunch = true
                launchHeroReady()
            }
            .iosPlexAmbient(hero ? heroItems.first { $0.ref == heroSelection } ?? heroItems.first : nil)
        }
        .loadsYearInReview(into: $yearInReviewOnHome, when: showsHomeCards)
        .loadsSmartCollections(into: $collections, when: showsHomeCards)
        // The pages' full-screen backdrops are slow the first time; load them before they open.
        .task(id: yearInReviewOnHome?.id) {
            guard let art = yearInReviewOnHome?.artwork else { return }
            for url in art.backdrops + art.posters { _ = await IOSArtworkCache.shared.image(for: url) }
        }
        .fullScreenCover(item: $openYearInReview) { session in
            YearInReviewPages(session: session) { IOSPlexImage(url: $0) }
        }
    }

    /// Nil once the launch splash has been told.
    private var reportsPage: ((MediaItemRef) -> Void)? {
        toldLaunch ? nil : { _ = shownHeroPages.insert($0) }
    }

    @ViewBuilder
    private var homeCards: some View {
        yearInReviewCard
        IOSStreamingShelf(platforms: collections?.platforms ?? [], opensAll: true)
    }

    private var yearInReviewCard: some View {
        YearInReviewCard(session: $yearInReviewOnHome, margin: IOSShelfGeometry.leading) { openYearInReview = $0 }
    }

    /// Warms the hero pages' logos and art at the size the hero requests.
    /// Continue Watching cards warm their own look-ahead as they appear.
    private func prefetchHero(width: CGFloat) async {
        await browse.prefetchArtwork(heroItems.map {
            ($0, IOSItemArtwork.url(browse, item: $0, kind: .backdrop, width: width, aspectRatio: 16 / 9, scale: displayScale))
        })
    }

    private func heroPageWidth(_ proxy: GeometryProxy) -> CGFloat {
        IOSPlexHomeHero.pageWidth(proxy.size.width, bleed: proxy.safeAreaInsets)
    }

    private func fullSize(_ proxy: GeometryProxy) -> CGSize {
        CGSize(width: proxy.size.width, height: proxy.size.height + proxy.safeAreaInsets.top)
    }
}

extension IOSPlexHeroFeed where Above == EmptyView {
    init(rows: [MediaHub], heroItems: [MediaItem], refresh: @escaping () async -> Void, @ViewBuilder below: () -> Below) {
        self.init(rows: rows, heroItems: heroItems, refresh: refresh, above: { EmptyView() }, below: below)
    }
}

extension IOSPlexHeroFeed where Above == EmptyView, Below == EmptyView {
    init(rows: [MediaHub], heroItems: [MediaItem], refresh: @escaping () async -> Void) {
        self.init(rows: rows, heroItems: heroItems, refresh: refresh, above: { EmptyView() }, below: { EmptyView() })
    }
}

extension View {
    /// With a hero the title goes and the bar turns clear over the artwork. An iPhone keeps its title: there, the titles
    /// put forward are cards under it.
    func iosPlexHeroChrome(hero: Bool, title: String) -> some View {
        modifier(IOSPlexHeroChrome(hasItems: hero, title: title))
    }
}

private struct IOSPlexHeroChrome: ViewModifier {
    let hasItems: Bool
    let title: String
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        let hero = hasItems && sizeClass != .compact
        content
            .background(hero ? AnyShapeStyle(.clear) : AnyShapeStyle(AppTheme.background))
            .pageTitle(hero ? "" : title, display: hero ? .inline : .inlineLarge)
            .toolbar(removing: hero ? .title : nil)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    }
}
