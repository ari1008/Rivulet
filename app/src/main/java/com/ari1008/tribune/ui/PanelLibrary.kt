// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.films.FilmFolder

private val SORTS = listOf(Sort.ADDED to R.string.sort_added, Sort.TITLE to R.string.sort_title, Sort.RELEASED to R.string.sort_released, Sort.RATING to R.string.sort_rating)

/** The films, or the series, of the subscription: the panel's folders, and the same grid as a server's library. */
@Composable
fun PanelLibrary(app: TribuneApp, ofSeries: Boolean, navigator: Navigator) {
    val films = app.films
    val shield by app.adults.shield.collectAsStateWithLifecycle()
    val locks by app.adults.locksSomething.collectAsStateWithLifecycle()
    val state by films.state.collectAsStateWithLifecycle()
    var folder by rememberSaveable { mutableStateOf<String?>(null) }
    var sort by rememberSaveable { mutableStateOf(Sort.ADDED) }
    var unwatched by rememberSaveable { mutableStateOf(false) }
    var kept by rememberSaveable { mutableStateOf(false) }
    var choosing by rememberSaveable { mutableStateOf(false) }

    // Another answer of the lock, or another list, is another page.
    val mark = "$ofSeries:${shield.isOpen}:${if (ofSeries) state.series else state.films}"
    val folders = rememberLoaded(films, "folders:$mark") { films.folders(ofSeries) }.value.orEmpty()
    val chosen = folders.firstOrNull { it.id == folder }
    if (choosing) {
        BackHandler { choosing = false }
        FolderList(folders) { folder = it?.id; kept = false; choosing = false }
        return
    }
    Column(Modifier.fillMaxSize(), Arrangement.spacedBy(10.dp)) {
        Shelf(gap = 8.dp, vertical = 0.dp) {
            // Always there: added once the folders are read, it would come in out of sight.
            item("folder") { Chip(chosen?.name ?: stringResource(R.string.iptv_every_folder), chosen != null, { choosing = true }, icon = Icons.down) }
            item("kept") { Chip(stringResource(R.string.my_list), kept, { kept = !kept }) }
            if (!kept) {
                items(SORTS, key = { it.first }) { (value, name) -> Chip(stringResource(name), value == sort, { sort = value }) }
                item("unwatched") { Chip(stringResource(R.string.unwatched_only), unwatched, { unwatched = !unwatched }) }
            }
            if (locks) item("adults") {
                Chip(stringResource(if (shield.isOpen) R.string.adult_lock_now else R.string.adult), false, { if (shield.isOpen) app.adults.shut() else navigator.open(Page.Adults) }, icon = Icons.lock)
            }
        }
        if (kept) { FavoritesGrid(films, navigator); return@Column }
        val library = Library(listOfNotNull(if (ofSeries) PANEL_SERIES else PANEL_FILMS, chosen?.id).joinToString("/"), "", if (ofSeries) Kind.SERIES else Kind.MOVIE)
        val underWay = if (chosen == null && !unwatched) rememberLoaded(films, "underWay:$mark") { films.underWay(ofSeries) }.value.orEmpty() else emptyList()
        // There even when empty, for the same reason as the folders.
        val header = @Composable {
            if (underWay.isNotEmpty()) TitleRow("underWay", stringResource(R.string.continue_watching), underWay, wide = true) { navigator.open(Page.Play(it.id)) }
        }
        ListingGrid(films, "panel:$mark:${library.id}:$sort:$unwatched", navigator, header) { films.titles(library, sort, unwatched, it) }
    }
}

/** A panel can have hundreds of folders. */
@Composable
private fun FolderList(folders: List<FilmFolder>, onPick: (FilmFolder?) -> Unit) {
    val m = LocalMetrics.current
    PageScroll {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = m.margin - 8.dp, vertical = 8.dp)) {
            item("every") { FolderLine(stringResource(R.string.iptv_every_folder), Modifier.remembersFocus("folder:")) { onPick(null) } }
            items(folders, key = { it.id }) { FolderLine(it.name, Modifier.remembersFocus("folder:${it.id}")) { onPick(it) } }
        }
    }
}

@Composable
private fun FolderLine(name: String, spot: Modifier, onPick: () -> Unit) {
    Pressable(onPick, spot.fillMaxWidth(), grows = false) { Text(name, Modifier.padding(horizontal = 8.dp, vertical = 13.dp), style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis) }
}
