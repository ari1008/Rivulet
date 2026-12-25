// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.tonight

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Home
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.live.Reading
import com.ari1008.tribune.live.hour
import com.ari1008.tribune.sport.Broadcast
import com.ari1008.tribune.sport.EventCard
import com.ari1008.tribune.sport.Follows
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.rememberSportScene
import com.ari1008.tribune.sport.shownName
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.TitleRow
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.facts
import com.ari1008.tribune.ui.rememberLoaded
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.openedPage
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay

private suspend fun matches(app: TribuneApp, follows: Follows): List<SportEvent> = coroutineScope {
    val now = System.currentTimeMillis()
    val evening = TonightPlan.evening(now)
    // A match under way counts too, whatever the time of day.
    val from = minOf(evening.start, now) - 6 * 3_600_000L
    val found = TonightPlan.competitions(follows).map { competition -> async { runCatching { app.sports.events(competition, from, evening.end) }.getOrDefault(emptyList()) } }.awaitAll().flatten()
    TonightPlan.matches(found.filter(follows::caresAbout), evening, follows::hasTeamOf)
}

/** The evening on one page: the person's matches, the next episode of their series, and one film. */
@Composable
fun TonightPage(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    val m = LocalMetrics.current
    val scene = rememberSportScene(app, navigator)
    val live by app.live.state.collectAsStateWithLifecycle()
    var events by remember { mutableStateOf<List<SportEvent>?>(null) }
    var channels by remember { mutableStateOf<Map<String, List<Broadcast>>>(emptyMap()) }
    LaunchedEffect(Unit) { app.live.open() }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner, scene.follows) {
        owner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) {
                val found = matches(app, scene.follows)
                events = found
                // Scores move only while something is on.
                delay(if (found.any { it.isLive }) 30_000 else 300_000)
            }
        }
    }
    LaunchedEffect(events, live.channels, live.guide, live.reading == Reading.NOTHING) {
        val found = events ?: return@LaunchedEffect
        if (live.reading != Reading.NOTHING) return@LaunchedEffect
        channels = app.broadcasts.broadcasts(found)
        app.sport.remember(channels, found)
    }

    val home = rememberLoaded(server, "home") { server.home() }.value
    val kept = rememberLoaded(server, "favorites") { server.favorites() }.value
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    val films by produceState(emptyList<Title>(), home, kept, catalog.titles) {
        // Not before both answers: a film shown, then swapped for another, is a film lost.
        if (home != null && kept != null) value = TonightPlan.films(kept, app.catalog.entries.map { it.title }.ifEmpty { home.films }, TonightPlan.evening(System.currentTimeMillis()))
    }
    var pick by rememberSaveable { mutableIntStateOf(0) }
    val episodes = remember(home) { TonightPlan.episodes(home?.resume.orEmpty()) }

    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(8.dp)) {
        PageHeader(stringResource(R.string.tonight), navigator::back)
        PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
            item("matches") {
                Column(Modifier.padding(top = 12.dp), Arrangement.spacedBy(6.dp)) {
                    SectionTitle(stringResource(R.string.tonight_matches))
                    val shown = events
                    when {
                        scene.follows.isEmpty -> ActionButton(stringResource(R.string.tonight_follow), { navigator.open(Page.SportBrowse) }, Modifier.padding(horizontal = m.margin, vertical = 6.dp).remembersFocus("follow", first = true), Icons.star)
                        shown == null -> Box(Modifier.fillMaxWidth().height(172.dp), Alignment.Center) { CircularProgressIndicator(Modifier.size(28.dp), Palette.progress, trackColor = Palette.track) }
                        shown.isEmpty() -> Text(stringResource(R.string.tonight_no_match), Modifier.padding(horizontal = m.margin), Palette.secondary)
                        else -> Shelf { items(shown, key = { it.id }) { EventCard(scene, it, channels[it.id].orEmpty(), Modifier.remembersFocus("card:${it.id}", first = it === shown[0])) } }
                    }
                }
            }
            if (episodes.isNotEmpty()) item("shows") { TitleRow("shows", stringResource(R.string.tonight_shows), episodes, wide = true) { navigator.open(Page.Play(it.id)) } }
            films.getOrNull(pick % films.size.coerceAtLeast(1))?.let { film ->
                item("film") { Film(server, film, scene.now, events.orEmpty(), hasOthers = films.size > 1, onOther = { pick++ }) { navigator.open(Page.Detail(film.id)) } }
            }
        } }
    }
}
private val Home.films get() = (resume + rows.flatMap { it.titles })

@Composable
private fun Film(server: MediaServer, listed: Title, now: Long, matches: List<SportEvent>, hasOthers: Boolean, onOther: () -> Unit, onOpen: () -> Unit) {
    val m = LocalMetrics.current
    // The library is kept without its summaries.
    val film = rememberLoaded(server, "detail:${listed.id}") { server.detail(listed.id) }.value?.title ?: listed
    Column(Modifier.padding(top = 22.dp, start = m.margin, end = m.margin), Arrangement.spacedBy(10.dp)) {
        Row(Modifier.widthIn(max = 760.dp).fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Text(stringResource(R.string.tonight_film), Modifier.weight(1f), style = Type.section)
            if (hasOthers) ActionButton(stringResource(R.string.tonight_other), onOther, Modifier.remembersFocus("other"), Icons.replay)
        }
        Pressable(onOpen, Modifier.fillMaxWidth().widthIn(max = 760.dp).remembersFocus("film"), RoundedCornerShape(14.dp), grows = false) {
            Row(Modifier.padding(6.dp), Arrangement.spacedBy(16.dp)) {
                Artwork(film.poster, m.poster, film.name, Modifier.widthIn(max = m.poster).aspectRatio(2f / 3f))
                Column(Modifier.weight(1f), Arrangement.spacedBy(6.dp)) {
                    Text(film.name, style = Type.section, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(listOf(facts(film), film.genres.take(2).joinToString(", ")).filter { it.isNotEmpty() }.joinToString(" · "), color = Palette.secondary, style = Type.small)
                    TonightPlan.end(film, now)?.let { end ->
                        val next = TonightPlan.matchAfter(end, now, matches)
                        Text(if (next == null) stringResource(R.string.tonight_ends, hour(end)) else stringResource(R.string.tonight_ends_before, hour(end), next.shownName()), color = Palette.progress, style = Type.label)
                    }
                    film.overview?.let { Text(it, color = Palette.secondary, style = Type.small, maxLines = if (m.isPhone) 5 else 6, overflow = TextOverflow.Ellipsis) }
                }
            }
        }
    }
}
