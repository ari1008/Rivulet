// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.ari1008.tribune.R
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Title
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

/** A library read page after page as it scrolls, however large it is. */
@Stable
private class Listing(private val load: suspend (start: Int) -> com.ari1008.tribune.data.TitlePage) {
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
fun LibraryPage(server: EmbyServer, firstId: String?, navigator: Navigator) {
    val libraries = rememberLoaded(server, "libraries") { server.libraries() }
    val list = libraries.value
    when {
        list != null && list.isEmpty() -> Message(stringResource(R.string.empty_library))
        list != null -> LibraryContent(server, list, firstId, navigator)
        libraries.error != null -> Message(explain(libraries.error!!), action = stringResource(R.string.retry), onAction = libraries::retry)
        else -> Waiting()
    }
}

/** "My list" is the server's favourites, shown as one more library. */
private const val FAVORITES = "favorites"

@Composable
private fun LibraryContent(server: EmbyServer, libraries: List<Library>, firstId: String?, navigator: Navigator) {
    val m = LocalMetrics.current
    var chosen by rememberSaveable { mutableStateOf(firstId ?: libraries.first().id) }
    var sort by rememberSaveable { mutableStateOf(Sort.TITLE) }
    var unwatched by rememberSaveable { mutableStateOf(false) }
    val library = libraries.firstOrNull { it.id == chosen }

    Column(Modifier.fillMaxSize().underBar(), Arrangement.spacedBy(10.dp)) {
        ChipRow(libraries.map { it.id } + FAVORITES, chosen, { id -> libraries.firstOrNull { it.id == id }?.name ?: stringResource(R.string.my_list) }, { it }) { chosen = it }
        if (library != null) Shelf(gap = 8.dp, vertical = 0.dp) {
            items(SORTS.size) { i -> Chip(stringResource(SORTS[i].second), SORTS[i].first == sort, { sort = SORTS[i].first }) }
            item { Chip(stringResource(R.string.unwatched_only), unwatched, { unwatched = !unwatched }) }
        }
        if (library == null) {
            val favorites = rememberLoaded(server, FAVORITES) { server.favorites() }
            val titles = favorites.value
            when {
                titles != null && titles.isEmpty() -> Message(stringResource(R.string.empty_library))
                titles != null -> TitleGrid(titles, navigator)
                favorites.error != null -> Message(explain(favorites.error!!), action = stringResource(R.string.retry), onAction = favorites::retry)
                else -> Waiting()
            }
            return@Column
        }
        val key = "library:$chosen:$sort:$unwatched"
        @Suppress("UNCHECKED_CAST")
        val listing = remember(key) {
            (server.remembered[key] as? Listing) ?: Listing { server.titles(library, sort, unwatched, it) }.also { server.remembered.put(key, it) }
        }
        val grid = rememberSaveable(key, saver = LazyGridState.Saver) { LazyGridState() }
        LaunchedEffect(listing) {
            snapshotFlow { (grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0) to listing.titles.size }.distinctUntilChanged()
                .collect { (last, count) -> if (last >= count - 24 && listing.error == null) listing.more() }
        }
        when {
            listing.titles.isNotEmpty() -> TitleGrid(listing.titles, navigator, grid)
            listing.total == 0 -> Message(stringResource(R.string.empty_library))
            listing.error != null -> {
                var tries by remember { mutableIntStateOf(0) }
                LaunchedEffect(tries) { if (tries > 0) listing.more() }
                Message(explain(listing.error!!), action = stringResource(R.string.retry), onAction = { tries++ })
            }
            else -> Waiting()
        }
    }
}

@Composable
fun TitleGrid(titles: List<Title>, navigator: Navigator, state: LazyGridState = rememberLazyGridState()) {
    val m = LocalMetrics.current
    PageScroll { LazyVerticalGrid(
        GridCells.Adaptive(if (m.isPhone) 104.dp else m.poster), Modifier.fillMaxSize(), state,
        PaddingValues(m.margin, 6.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(m.gap), horizontalArrangement = Arrangement.spacedBy(m.gap),
    ) {
        items(titles, key = { it.id }) { title ->
            PosterCard(title, Modifier.fillMaxWidth(), m.poster, Modifier.remembersFocus("grid:${title.id}")) { navigator.open(Page.Detail(title.id)) }
        }
    } }
}

@Composable
fun SearchPage(server: EmbyServer, navigator: Navigator) {
    var text by rememberSaveable { mutableStateOf("") }
    var found by remember { mutableStateOf<List<Title>?>(null) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    LaunchedEffect(text) {
        error = null
        val asked = text.trim()
        if (asked.length < 2) { found = null; return@LaunchedEffect }
        // Not one request per letter.
        if (found != null || asked.isNotEmpty()) delay(350)
        try { found = server.search(asked) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
    }
    Column(Modifier.fillMaxSize().underBar().imePadding(), Arrangement.spacedBy(12.dp)) {
        Field(text, { text = it }, stringResource(R.string.search_hint), KeyboardType.Text, modifier = Modifier.padding(horizontal = LocalMetrics.current.margin), last = true)
        val titles = found
        when {
            error != null -> Message(explain(error!!))
            titles == null -> Unit
            titles.isEmpty() -> Message(stringResource(R.string.nothing_found, text.trim()))
            else -> TitleGrid(titles, navigator)
        }
    }
}

@Composable
fun PersonPage(server: EmbyServer, page: Page.Person, navigator: Navigator) {
    val titles = rememberLoaded(server, "person:${page.id}") { server.withPerson(page.id) }
    Column(Modifier.fillMaxSize().statusBarsPadding().padding(top = 16.dp), Arrangement.spacedBy(12.dp)) {
        PageHeader(page.name, navigator::back)
        val list = titles.value
        when {
            list != null && list.isEmpty() -> Message(stringResource(R.string.empty_library))
            list != null -> TitleGrid(list, navigator)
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
