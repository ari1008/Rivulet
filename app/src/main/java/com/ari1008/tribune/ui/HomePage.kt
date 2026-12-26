// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.catalog.PlatformShelf
import com.ari1008.tribune.catalog.rememberCollections
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Home
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Title

@Composable
fun HomePage(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    LaunchedEffect(Unit) { app.live.open(); app.films.read() }
    val films by app.films.state.collectAsStateWithLifecycle()
    val panel = if (films.films > 0 && peopleHere(app).childAge == null) rememberLoaded(app.films, "newest") { app.films.titles(Library(PANEL_FILMS, "", Kind.MOVIE), Sort.ADDED, false, 0, 24).titles }.value.orEmpty() else emptyList()
    val home = rememberLoaded(server, "home") { server.home() }
    val value = home.value
    when {
        value != null && value.rows.isEmpty() && value.resume.isEmpty() -> Message(stringResource(R.string.empty_home), action = stringResource(R.string.retry), onAction = home::retry)
        value != null -> HomeContent(app, server, value, panel, navigator)
        home.error != null -> NoAnswer(app, server, home.error!!, home::retry, navigator)
        else -> Waiting()
    }
}

@Composable
private fun HomeContent(app: TribuneApp, server: MediaServer, home: Home, panel: List<Title>, navigator: Navigator) {
    val m = LocalMetrics.current
    val collections by rememberCollections(app)
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    val others = rememberLoaded(server, "every library") { everyLibrary(server) }.value.orEmpty().filter { it.kind == Kind.MUSIC || it.kind == Kind.PHOTOS }
    val silent by server.silent.collectAsStateWithLifecycle()
    val open = { title: Title -> navigator.open(Page.Detail(title.id)) }
    PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
        if (m.isPhone) item("bar") {
            Column(Modifier.statusBarsPadding().padding(top = 12.dp, bottom = 12.dp), Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.app_name), Modifier.padding(horizontal = m.margin), style = Type.page)
                ChipRow(home.libraries, null, { it.name }, { it.id }) { navigator.tab(Page.Library(it.id)) }
            }
        }
        home.featured?.let { title -> item("featured") { Featured(title, navigator) } }
        // Without a word, its films would seem to be gone.
        if (silent.isNotEmpty()) item("silent") { Text(stringResource(R.string.server_silent, silent.joinToString(", ")), Modifier.padding(horizontal = m.margin).padding(top = 12.dp), Palette.secondary, style = Type.small) }
        item("shortcuts") {
            Shelf(Modifier.padding(top = 14.dp), gap = 8.dp, vertical = 0.dp) {
                item { Chip(stringResource(R.string.tonight), false, { navigator.open(Page.Tonight) }, Modifier.remembersFocus("tonight"), Icons.calendar) }
                item { Chip(stringResource(R.string.collections), false, { navigator.open(Page.Collections) }, Modifier.remembersFocus("collections"), Icons.tiles) }
                items(others, key = { "library:${it.id}" }) { Chip(it.name, false, { navigator.tab(Page.Library(it.id)) }, Modifier.remembersFocus("library:${it.id}"), if (it.kind == Kind.MUSIC) Icons.note else Icons.photo) }
                if (seerr != null && app.people.state.value.childAge == null) item { Chip(stringResource(R.string.requests), false, { navigator.open(Page.Requests()) }, Modifier.remembersFocus("requests"), Icons.plus) }
            }
        }
        if (home.resume.isNotEmpty()) item("resume") {
            // Straight to the picture: this row is for carrying on.
            TitleRow("resume", stringResource(R.string.continue_watching), home.resume, wide = true) { navigator.open(Page.Play(it.id)) }
        }
        items(home.rows, key = { it.library.id }) { row ->
            TitleRow(row.library.id, stringResource(R.string.recently_added, row.library.name), row.titles, wide = false, onOpen = open)
        }
        collections?.platforms?.takeIf { it.isNotEmpty() }?.let { platforms -> item("platforms") { PlatformShelf(app, platforms, navigator) } }
        // Apart from the server's rows, and named for what it is.
        if (panel.isNotEmpty()) item(PANEL_FILMS) { TitleRow(PANEL_FILMS, stringResource(R.string.iptv_newest), panel, wide = false, onOpen = open) }
    } }
}

@Composable
private fun Featured(title: Title, navigator: Navigator) {
    val m = LocalMetrics.current
    val shape = RoundedCornerShape(if (m.form == Form.TABLET) 0.dp else 16.dp)
    val frame = if (m.form == Form.TABLET) Modifier else Modifier.padding(horizontal = m.margin)
    Box(frame.fillMaxWidth().height(m.hero).clip(shape)) {
        // Not the poster, even on a phone: the name is already written on it.
        val picture = title.backdrop ?: title.poster
        Artwork(picture, LocalConfiguration.current.screenWidthDp.dp, "", Modifier.fillMaxSize().then(if (m.isTv) Modifier.shadeStart() else Modifier.shadeBottom()))
        Column(
            Modifier.align(if (m.isTv) Alignment.CenterStart else Alignment.BottomStart).padding(if (m.isPhone) 16.dp else 32.dp).widthIn(max = if (m.isPhone) Dp.Unspecified else 440.dp),
            Arrangement.spacedBy(10.dp), if (m.isPhone) Alignment.CenterHorizontally else Alignment.Start,
        ) {
            TitleName(title)
            Text(listOf(facts(title), title.genres.take(2).joinToString(", ")).filter { it.isNotEmpty() }.joinToString(" · "), style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (!m.isPhone) title.overview?.let { Text(it, maxLines = 2, overflow = TextOverflow.Ellipsis) }
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp)) {
                val size = if (m.isPhone) Modifier.weight(1f) else Modifier
                ActionButton(stringResource(if (title.positionMs > 0) R.string.resume else R.string.play), { navigator.open(Page.Play(title.id)) }, size.remembersFocus("featured:play", first = true), Icons.play, main = true)
                ActionButton(stringResource(R.string.details), { navigator.open(Page.Detail(title.id)) }, size.remembersFocus("featured:details"), Icons.info)
            }
        }
    }
}

/** The film's own lettering when the server has it. */
@Composable
fun TitleName(title: Title) {
    val m = LocalMetrics.current
    if (title.logo != null) AsyncImage(title.logo.sized(640), title.headline, Modifier.height(if (m.isPhone) 84.dp else 76.dp).widthIn(max = 280.dp), contentScale = ContentScale.Fit, alignment = if (m.isPhone) Alignment.Center else Alignment.CenterStart)
    else Text(title.headline, style = Type.hero, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = if (m.isPhone) TextAlign.Center else TextAlign.Start)
}
