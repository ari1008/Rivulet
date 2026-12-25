// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items as lines
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.runtime.toMutableStateList
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.catalog.PersonCard
import com.ari1008.tribune.catalog.SearchHits
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitlePage
import com.ari1008.tribune.data.TitleSource
import com.ari1008.tribune.live.SheetLine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged

/** Room for the bar that floats over a tablet's pages. */
@Composable
fun Modifier.underBar(): Modifier = when (LocalMetrics.current.form) {
    Form.PHONE -> statusBarsPadding().padding(top = 12.dp)
    Form.TABLET -> statusBarsPadding().padding(top = 72.dp)
    Form.TV -> this
}

/** Room above a page opened from another, which has no bar over it. */
@Composable
fun Modifier.openedPage(): Modifier = statusBarsPadding().padding(top = if (LocalMetrics.current.isTv) 24.dp else 16.dp)

/** A library read page after page as it scrolls, however large it is. */
@Stable
private class Listing(private val load: suspend (start: Int) -> TitlePage) {
    var titles by mutableStateOf<List<Title>>(emptyList()); private set
    var total by mutableIntStateOf(-1); private set
    var error by mutableStateOf<Throwable?>(null)
    private var reading = false

    suspend fun more() {
        if (reading || (total >= 0 && titles.size >= total)) return
        reading = true
        try {
            val page = load(titles.size)
            // A title added meanwhile shifts the pages: the same one could come twice.
            titles = (titles + page.titles).distinctBy { it.id }
            total = if (page.titles.isEmpty()) titles.size else page.total
            error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e
        } finally {
            reading = false
        }
    }
}

private val SORTS = listOf(Sort.TITLE to R.string.sort_title, Sort.ADDED to R.string.sort_added, Sort.RELEASED to R.string.sort_released, Sort.RATING to R.string.sort_rating)

@Composable
fun LibraryPage(app: TribuneApp, server: MediaServer, firstId: String?, navigator: Navigator) {
    LaunchedEffect(Unit) { app.live.open(); app.films.read() }
    val libraries = rememberLoaded(server, "libraries") { server.libraries() }
    val list = libraries.value
    when {
        list != null && list.isEmpty() -> Message(stringResource(R.string.empty_library))
        list != null -> LibraryContent(app, server, list, firstId, navigator)
        libraries.error != null -> NoAnswer(app, server, libraries.error!!, libraries::retry, navigator)
        else -> Waiting()
    }
}

/** "My list" is the server's favourites, shown as one more library. */
private const val COLLECTIONS = "collections"
internal const val FAVORITES = "favorites"
const val PANEL_FILMS = "iptv:films"
const val PANEL_SERIES = "iptv:series"

@Composable
private fun LibraryContent(app: TribuneApp, server: MediaServer, libraries: List<Library>, firstId: String?, navigator: Navigator) {
    val films by app.films.state.collectAsStateWithLifecycle()
    var chosen by rememberSaveable { mutableStateOf(firstId ?: libraries.first().id) }
    var sort by rememberSaveable { mutableStateOf(Sort.TITLE) }
    var unwatched by rememberSaveable { mutableStateOf(false) }
    val library = libraries.firstOrNull { it.id == chosen }

    val panel = listOfNotNull(PANEL_FILMS.takeIf { films.films > 0 }, PANEL_SERIES.takeIf { films.series > 0 })
    val names = mapOf(FAVORITES to stringResource(R.string.my_list), PANEL_FILMS to stringResource(R.string.iptv_films), PANEL_SERIES to stringResource(R.string.iptv_series), COLLECTIONS to stringResource(R.string.collections))

    Column(Modifier.fillMaxSize().underBar(), Arrangement.spacedBy(10.dp)) {
        ChipRow(libraries.map { it.id } + FAVORITES + panel + COLLECTIONS, chosen, { id -> libraries.firstOrNull { it.id == id }?.name ?: names[id].orEmpty() }, { it }) { if (it == COLLECTIONS) navigator.open(Page.Collections) else chosen = it }
        if (chosen == PANEL_FILMS || chosen == PANEL_SERIES) {
            // Its own state, so that one does not open on the other's folder.
            key(chosen) { PanelLibrary(app, chosen == PANEL_SERIES, navigator) }
            return@Column
        }
        if (library != null) Shelf(gap = 8.dp, vertical = 0.dp) {
            items(SORTS.size) { i -> Chip(stringResource(SORTS[i].second), SORTS[i].first == sort, { sort = SORTS[i].first }) }
            item { Chip(stringResource(R.string.unwatched_only), unwatched, { unwatched = !unwatched }) }
        }
        if (library == null) FavoritesGrid(server, navigator)
        else ListingGrid(server, "library:$chosen:$sort:$unwatched", navigator) { server.titles(library, sort, unwatched, it) }
    }
}

@Composable
internal fun FavoritesGrid(source: TitleSource, navigator: Navigator) {
    val favorites = rememberLoaded(source, FAVORITES) { source.favorites() }
    val titles = favorites.value
    when {
        titles != null && titles.isEmpty() -> Message(stringResource(R.string.empty_library))
        titles != null -> TitleGrid(titles, navigator)
        favorites.error != null -> Message(explain(favorites.error!!), action = stringResource(R.string.retry), onAction = favorites::retry)
        else -> Waiting()
    }
}

/** Titles read page after page as the grid scrolls, under what [header] puts above them. */
@Composable
internal fun ListingGrid(source: TitleSource, key: String, navigator: Navigator, header: (@Composable () -> Unit)? = null, load: suspend (start: Int) -> TitlePage) {
    @Suppress("UNCHECKED_CAST")
    val listing = remember(source, key) { (source.remembered[key] as? Listing) ?: Listing(load).also { source.remembered.put(key, it) } }
    val grid = rememberSaveable(key, saver = LazyGridState.Saver) { LazyGridState() }
    LaunchedEffect(listing) {
        snapshotFlow { (grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0) to listing.titles.size }.distinctUntilChanged()
            .collect { (last, count) -> if (last >= count - 24 && listing.error == null) listing.more() }
    }
    when {
        listing.titles.isNotEmpty() -> TitleGrid(listing.titles, navigator, grid, header)
        listing.total == 0 -> Message(stringResource(R.string.empty_library))
        listing.error != null -> {
            var tries by remember { mutableIntStateOf(0) }
            LaunchedEffect(tries) { if (tries > 0) listing.more() }
            Message(explain(listing.error!!), action = stringResource(R.string.retry), onAction = { tries++ })
        }
        else -> Waiting()
    }
}

@Composable
fun TitleGrid(titles: List<Title>, navigator: Navigator, state: LazyGridState = rememberLazyGridState(), header: (@Composable () -> Unit)? = null, takesFocus: Boolean = false) {
    val m = LocalMetrics.current
    PageScroll { LazyVerticalGrid(
        GridCells.Adaptive(if (m.isPhone) 104.dp else m.poster), Modifier.fillMaxSize(), state,
        PaddingValues(m.margin, 6.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(m.gap), horizontalArrangement = Arrangement.spacedBy(m.gap),
    ) {
        if (header != null) item("header", { GridItemSpan(maxLineSpan) }) { Box(Modifier.pastMargins(m.margin)) { header() } }
        posters(titles, navigator, takesFocus)
    } }
}

private fun LazyGridScope.posters(titles: List<Title>, navigator: Navigator, takesFocus: Boolean = false) = items(titles, key = { it.id }) { title ->
    PosterCard(title, Modifier.fillMaxWidth(), LocalMetrics.current.poster, Modifier.remembersFocus("grid:${title.id}", first = title === titles[0] && takesFocus)) { navigator.open(Page.Detail(title.id)) }
}

/** Gives a row its own margins back inside a grid that already has some. */
private fun Modifier.pastMargins(margin: Dp) = layout { measurable, constraints ->
    val more = margin.roundToPx() * 2
    val placed = measurable.measure(constraints.copy(minWidth = constraints.maxWidth + more, maxWidth = constraints.maxWidth + more))
    layout(constraints.maxWidth, placed.height) { placed.place(-more / 2, 0) }
}

private val RECENTS_SAVER = listSaver<SnapshotStateList<String>, String>({ it.toList() }, { it.toMutableStateList() })
private enum class SearchScope(val title: Int, val kind: Kind?) { ALL(R.string.search_all, null), FILMS(R.string.search_films, Kind.MOVIE), SERIES(R.string.search_series, Kind.SERIES) }

/** Answers as fast as it is typed from what the device knows of the libraries; the server's answer adds episodes and what is new. */
@Composable
fun SearchPage(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { app.live.open(); app.films.read(); app.catalog.refresh() }
    val shield by app.adults.shield.collectAsStateWithLifecycle()
    val saved = remember { app.getSharedPreferences("search", Context.MODE_PRIVATE) }
    val recents = rememberSaveable(saver = RECENTS_SAVER) { saved.getString("recents", null).orEmpty().split('\n').filter { it.isNotEmpty() }.toMutableStateList() }
    var panel by remember { mutableStateOf<List<Title>>(emptyList()) }
    var text by rememberSaveable { mutableStateOf("") }
    var scope by rememberSaveable { mutableStateOf(SearchScope.ALL) }
    var hits by remember { mutableStateOf(SearchHits()) }
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    // What was asked, once the server has answered.
    var answered by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    fun keep(all: List<String>) { recents.clear(); recents.addAll(all); saved.edit { putString("recents", all.joinToString("\n")) } }
    // Opening a result is when a search was worth keeping.
    val leaving by rememberUpdatedState(text.trim().takeIf { it.length > 1 && !hits.isEmpty })
    DisposableEffect(Unit) { onDispose { leaving?.let { term -> saved.edit { putString("recents", (listOf(term) + recents.filter { !it.equals(term, true) }).take(10).joinToString("\n")) } } } }

    LaunchedEffect(text, shield, catalog.search) {
        val asked = text.trim()
        error = null
        if (asked.isEmpty()) { hits = SearchHits(); panel = emptyList(); answered = null; return@LaunchedEffect }
        val instant = app.catalog.search(asked)
        if (!instant.isEmpty || asked != answered) hits = instant
        panel = if (asked.length < 2) emptyList() else runCatching { app.films.search(asked) }.getOrDefault(emptyList())
        if (asked.length < 2) { answered = asked; return@LaunchedEffect }
        // Not one request per letter.
        delay(300)
        try { hits = instant.merging(server.search(asked)) } catch (e: CancellationException) { throw e } catch (e: Exception) {
            // Out of reach of the server, the device's answer stands.
            if (instant.isEmpty) error = e
        }
        answered = asked
    }
    Column(Modifier.fillMaxSize().underBar().imePadding(), Arrangement.spacedBy(12.dp)) {
        Field(text, { text = it }, stringResource(R.string.search_hint), KeyboardType.Text, modifier = Modifier.padding(horizontal = LocalMetrics.current.margin), last = true)
        val kind = scope.kind
        when {
            text.isBlank() -> if (recents.isNotEmpty()) Recents(recents, { text = it }) { keep(emptyList()) }
            hits.isEmpty && panel.isEmpty() -> when {
                error != null -> Message(explain(error!!))
                text.trim().length < 2 -> Unit
                // What the server lacks can be asked for.
                answered == text.trim() -> if (seerr == null) Message(stringResource(R.string.nothing_found, text.trim())) else Message(stringResource(R.string.nothing_found, text.trim()), action = stringResource(R.string.requests_look), onAction = { navigator.open(Page.Requests(text.trim())) })
                else -> Waiting()
            }
            else -> {
                ChipRow(SearchScope.entries, scope, { stringResource(it.title) }, { it.name }) { scope = it }
                FoundGrid(
                    if (kind == null) hits else SearchHits(hits.titles.filter { it.kind == kind }, genres = hits.genres.map { g -> g.copy(titles = g.titles.filter { it.kind == kind }) }.filter { it.titles.isNotEmpty() }),
                    error, server.account.serverName, if (kind == null) panel else panel.filter { it.kind == kind }, navigator,
                )
            }
        }
    }
}

@Composable
private fun Recents(recents: List<String>, onPick: (String) -> Unit, onClear: () -> Unit) {
    val m = LocalMetrics.current
    PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 6.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        item("title") {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.search_recent), Modifier.weight(1f), style = Type.section)
                Chip(stringResource(R.string.search_clear), false, onClear)
            }
        }
        lines(recents, key = { it }) { SheetLine(it, Icons.replay) { onPick(it) } }
    } }
}

/** Films, series, episodes, people and genres of the server, then the subscription's titles, each under its name. */
@Composable
private fun FoundGrid(hits: SearchHits, error: Throwable?, server: String, panel: List<Title>, navigator: Navigator) {
    val m = LocalMetrics.current
    val heading = @Composable { text: String -> Text(text, Modifier.padding(top = 6.dp), style = Type.section, maxLines = 1) }
    val (episodes, titles) = remember(hits) { hits.titles.partition { it.kind == Kind.EPISODE } }
    PageScroll { LazyVerticalGrid(
        GridCells.Adaptive(if (m.isPhone) 104.dp else m.poster), Modifier.fillMaxSize(), rememberLazyGridState(),
        PaddingValues(m.margin, 6.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(m.gap), horizontalArrangement = Arrangement.spacedBy(m.gap),
    ) {
        fun whole(key: String, content: @Composable () -> Unit) = item(key, { GridItemSpan(maxLineSpan) }) { content() }
        fun row(key: String, title: @Composable () -> String, of: List<Title>, wide: Boolean, onOpen: (Title) -> Unit) = whole(key) { Box(Modifier.pastMargins(m.margin)) { TitleRow(key, title(), of, wide, onOpen) } }
        if (error != null) whole("error") { Text(explain(error), color = Palette.secondary) }
        if (titles.isNotEmpty()) {
            if (panel.isNotEmpty()) whole("server") { heading(server) }
            posters(titles, navigator)
        }
        if (hits.people.isNotEmpty()) whole("people") {
            Box(Modifier.pastMargins(m.margin)) {
                Column(Modifier.padding(top = 12.dp)) {
                    SectionTitle(stringResource(R.string.search_people))
                    Shelf { lines(hits.people, key = { it.id }) { PersonCard(it, null, Modifier.remembersFocus("person:${it.id}"), navigator) } }
                }
            }
        }
        if (episodes.isNotEmpty()) row("episodes", { stringResource(R.string.episodes) }, episodes, wide = true) { navigator.open(Page.Detail(it.id)) }
        for (genre in hits.genres) row("genre:${genre.name}", { genre.name }, genre.titles, wide = false) { navigator.open(Page.Detail(it.id)) }
        if (panel.isNotEmpty()) {
            whole("panel") { heading(stringResource(R.string.iptv)) }
            posters(panel, navigator)
        }
    } }
}

@Composable
fun PersonPage(server: MediaServer, page: Page.Person, navigator: Navigator) {
    val titles = rememberLoaded(server, "person:${page.id}") { server.withPerson(page.id) }
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(page.name, navigator::back)
        val list = titles.value
        when {
            list != null && list.isEmpty() -> Message(stringResource(R.string.empty_library))
            list != null -> TitleGrid(list, navigator, takesFocus = true)
            titles.error != null -> Message(explain(titles.error!!), action = stringResource(R.string.retry), onAction = titles::retry)
            else -> Waiting()
        }
    }
}

@Composable
fun PageHeader(name: String, onBack: () -> Unit) {
    val m = LocalMetrics.current
    Row(Modifier.padding(horizontal = m.margin), Arrangement.spacedBy(14.dp), androidx.compose.ui.Alignment.CenterVertically) {
        if (!m.isTv) RoundButton(Icons.back, stringResource(R.string.back), onBack)
        Text(name, style = Type.page, maxLines = 1)
    }
}
