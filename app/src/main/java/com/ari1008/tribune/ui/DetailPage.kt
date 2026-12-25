// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Person
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleDetail
import com.ari1008.tribune.data.TitleSource
import com.ari1008.tribune.services.Rating
import com.ari1008.tribune.tracking.RatingSheet
import com.ari1008.tribune.tracking.Tracked
import kotlinx.coroutines.launch

@Composable
fun DetailPage(app: TribuneApp, source: TitleSource, id: String, navigator: Navigator) {
    val detail = rememberLoaded(source, "detail:$id") { source.detail(id) }
    val value = detail.value
    when {
        value != null -> DetailContent(app, source, value, navigator)
        detail.error != null -> Message(explain(detail.error!!), action = stringResource(R.string.retry), onAction = detail::retry)
        else -> Waiting()
    }
}

@Composable
private fun DetailContent(app: TribuneApp, source: TitleSource, detail: TitleDetail, navigator: Navigator) {
    val m = LocalMetrics.current
    val title = detail.title
    val seriesId = if (title.kind == Kind.SERIES) title.id else null
    val seasons = if (seriesId != null) rememberLoaded(source, "seasons:$seriesId") { source.seasons(seriesId) }.value.orEmpty() else emptyList()
    // A list, as a series with nothing left to watch has none.
    val nextUp = if (seriesId != null) rememberLoaded(source, "next:$seriesId") { listOfNotNull(source.nextUp(seriesId)) }.value?.firstOrNull() else null
    var season by rememberSaveable(title.id) { mutableStateOf<String?>(null) }
    LaunchedEffect(seasons, nextUp) {
        if (season == null) season = seasons.firstOrNull { it.id == nextUp?.seasonId }?.id ?: seasons.firstOrNull()?.id
    }
    val seasonId = season
    val episodes = if (seriesId != null && seasonId != null) rememberLoaded(source, "episodes:$seasonId") { source.episodes(seriesId, seasonId) }.value.orEmpty() else emptyList()
    LaunchedEffect(title) { app.catalog.replace(title) }
    val keys by app.keys.keys.collectAsStateWithLifecycle()
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    val ratings by produceState(emptyList<Rating>(), title.id, keys, seerr) {
        if (title.kind == Kind.MOVIE || title.kind == Kind.SERIES) value = runCatching { source.identity(title) }.getOrNull()?.let { app.ratings.of(title.kind == Kind.MOVIE, it.ids) }.orEmpty()
    }
    val similar = rememberLoaded(source, "similar:${title.id}") { if (title.kind == Kind.EPISODE) emptyList() else source.similar(title.id) }.value.orEmpty()
    val copies = rememberLoaded(source, "copies:${title.id}") { (source as? MediaServer)?.copies(title).orEmpty() }.value.orEmpty()
    var version by rememberSaveable(title.id) { mutableStateOf<String?>(null) }
    val list = rememberLazyListState()

    Box(Modifier.fillMaxSize()) {
        PageScroll { LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(bottom = 32.dp)) {
            item("top") { Top(app, source, detail, nextUp ?: episodes.firstOrNull(), version, navigator) }
            if (ratings.isNotEmpty()) item("ratings") { RatingsRow(ratings) }
            if (detail.versions.size > 1) item("versions") {
                Column(Modifier.padding(top = 16.dp), Arrangement.spacedBy(8.dp)) {
                    SectionTitle(stringResource(R.string.versions))
                    ChipRow(detail.versions, detail.versions.firstOrNull { it.id == version } ?: detail.versions.first(), { v -> listOfNotNull(v.quality, "HDR".takeIf { v.hdr }, v.name.ifEmpty { null }).joinToString(" · ") }, { it.id }) { version = it.id }
                }
            }
            if (copies.isNotEmpty()) item("copies") {
                Column(Modifier.padding(top = 16.dp), Arrangement.spacedBy(8.dp)) {
                    SectionTitle(stringResource(R.string.also_on))
                    // It takes the place of this page: Back must not go through each server's.
                    ChipRow(copies, null, { it.server }, { it.title.id }) { navigator.replace(Page.Detail(it.title.id)) }
                }
            }
            if (seasons.isNotEmpty()) item("seasons") {
                Column(Modifier.padding(top = 22.dp, bottom = 6.dp), Arrangement.spacedBy(10.dp)) {
                    SectionTitle(stringResource(R.string.episodes))
                    if (seasons.size > 1) ChipRow(seasons, seasons.firstOrNull { it.id == season }, { seasonName(it) }, { it.id }) { season = it.id }
                    if (!m.isTv && episodes.isNotEmpty()) DownloadSeveral(app, source, title.id, episodes)
                }
            }
            if (m.isPhone) items(episodes, key = { "episode:${it.id}" }) { EpisodeLine(app, it, navigator) { navigator.open(Page.Play(it.id)) } }
            else if (episodes.isNotEmpty()) item("episodes") { EpisodeRow(app, episodes, nextUp, navigator) }
            if (detail.cast.isNotEmpty() || detail.directors.isNotEmpty()) item("names") {
                Column(Modifier.padding(horizontal = m.margin, vertical = 18.dp).widthIn(max = 720.dp), Arrangement.spacedBy(6.dp)) {
                    if (detail.directors.isNotEmpty()) Text(stringResource(R.string.directed_by, detail.directors.joinToString(", ")), color = Palette.secondary, style = Type.small)
                    if (detail.cast.isNotEmpty()) Text(stringResource(R.string.played_by, detail.cast.take(12).joinToString(", ")), color = Palette.secondary, style = Type.small)
                }
            }
            if (detail.people.isNotEmpty()) item("people") { People(detail.people) { navigator.open(Page.Person(it.id, it.name)) } }
            if (similar.isNotEmpty()) item("similar") { TitleRow("similar", stringResource(R.string.similar), similar, wide = false) { navigator.open(Page.Detail(it.id)) } }
        } }
        if (!m.isTv) RoundButton(Icons.back, stringResource(R.string.back), navigator::back, Modifier.statusBarsPadding().padding(start = m.margin, top = 12.dp), tint = Palette.background.copy(alpha = 0.6f))
    }
}

/** Every review score of the title, side by side. */
@Composable
fun RatingsRow(ratings: List<Rating>) {
    val locale = LocalConfiguration.current.locales[0]
    FlowRow(Modifier.padding(horizontal = LocalMetrics.current.margin, vertical = 10.dp), Arrangement.spacedBy(24.dp), Arrangement.spacedBy(10.dp)) {
        for (rating in ratings) Column(Modifier.semantics(mergeDescendants = true) {}) {
            Text(rating.text(locale), style = Type.section)
            Text(rating.source.about?.let { stringResource(it) } ?: rating.source.title, color = Palette.secondary, style = Type.small)
        }
    }
}

@Composable
private fun seasonName(season: Title): String = when (val number = season.seasonNumber) {
    null -> season.name
    0 -> stringResource(R.string.specials)
    else -> stringResource(R.string.season_number, number)
}

@Composable
private fun Top(app: TribuneApp, source: TitleSource, detail: TitleDetail, episode: Title?, version: String?, navigator: Navigator) {
    val m = LocalMetrics.current
    val title = detail.title
    val screen = LocalConfiguration.current
    val height = when (m.form) { Form.PHONE -> 340.dp; Form.TABLET -> (screen.screenHeightDp * 0.6f).coerceIn(420f, 640f).dp; Form.TV -> 400.dp }
    Column {
        Box(Modifier.fillMaxWidth().height(height)) {
            Artwork(title.backdrop ?: title.poster, screen.screenWidthDp.dp, "", Modifier.fillMaxSize().then(if (m.isPhone) Modifier else Modifier.shadeStart()).shadeBottom())
            Column(Modifier.align(Alignment.BottomStart).padding(horizontal = m.margin).widthIn(max = if (m.isTv) 640.dp else 520.dp), Arrangement.spacedBy(8.dp)) {
                if (title.kind == Kind.EPISODE) Text(title.seriesName.orEmpty(), color = Palette.secondary, style = Type.label)
                if (title.kind == Kind.EPISODE) Text(episodeName(title), style = Type.hero, maxLines = 2, overflow = TextOverflow.Ellipsis)
                else if (m.isPhone) Text(title.name, style = Type.hero, maxLines = 2, overflow = TextOverflow.Ellipsis) else TitleName(title)
                val quality = detail.versions.firstOrNull { it.id == version }?.quality ?: detail.versions.firstOrNull()?.quality
                Text(listOfNotNull(if (title.kind == Kind.EPISODE) episodeCode(title) else null, facts(title, quality)).joinToString(" · "), color = Palette.secondary, style = Type.label)
                if (!m.isPhone) {
                    title.overview?.let { Text(it, maxLines = if (m.isTv) 3 else 5, overflow = TextOverflow.Ellipsis) }
                    FlowRow(Modifier.padding(top = 6.dp), Arrangement.spacedBy(10.dp), Arrangement.spacedBy(10.dp)) { Actions(app, source, title, episode, version, navigator, Modifier) }
                }
            }
        }
        if (m.isPhone) Column(Modifier.padding(horizontal = m.margin, vertical = 14.dp), Arrangement.spacedBy(10.dp)) {
            Actions(app, source, title, episode, version, navigator, Modifier.fillMaxWidth())
            title.overview?.let { text ->
                var whole by rememberSaveable { mutableStateOf(false) }
                Pressable({ whole = !whole }, grows = false) { Text(text, maxLines = if (whole) Int.MAX_VALUE else 4, overflow = TextOverflow.Ellipsis) }
            }
        }
    }
}

@Composable
private fun Actions(app: TribuneApp, source: TitleSource, title: Title, episode: Title?, version: String?, navigator: Navigator, size: Modifier) {
    // A series plays its next episode; anything else plays itself.
    val target = if (title.kind == Kind.SERIES) episode else title
    val code = target?.takeIf { title.kind == Kind.SERIES }?.let { episodeCode(it) }
    val started = (target?.positionMs ?: 0) > 0
    if (target != null) {
        val label = when {
            started && code != null -> stringResource(R.string.resume_episode, code)
            started -> stringResource(R.string.resume)
            code != null -> stringResource(R.string.play_episode, code)
            else -> stringResource(R.string.play)
        }
        ActionButton(label, { navigator.open(Page.Play(target.id, version)) }, size.remembersFocus("play", first = true), Icons.play, main = true)
        if (started) ActionButton(stringResource(R.string.from_start), { navigator.open(Page.Play(target.id, version, atMs = 0)) }, size.remembersFocus("start"), Icons.replay)
    }
    val scope = rememberCoroutineScope()
    // Shown at once, put back if the server refuses.
    var played by remember(title.id, title.played) { mutableStateOf(title.played) }
    var favorite by remember(title.id, title.favorite) { mutableStateOf(title.favorite) }
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        ActionButton(stringResource(if (favorite) R.string.in_my_list else R.string.my_list), {
            favorite = !favorite
            scope.launch { runCatching { source.setFavorite(title.id, favorite) }.onFailure { favorite = title.favorite } }
        }, Modifier.remembersFocus("favorite"), if (favorite) Icons.star else Icons.starOutline)
        ActionButton(stringResource(if (played) R.string.watched else R.string.mark_watched), {
            played = !played
            scope.launch { runCatching { source.setPlayed(title.id, played) }.onFailure { played = title.played } }
        }, Modifier.remembersFocus("played"), Icons.check.takeIf { played })
    }
    if (title.kind == Kind.MOVIE || title.kind == Kind.SERIES) RateButton(app, title)
    if (!LocalMetrics.current.isTv && title.kind != Kind.SERIES) DownloadButton(app, title, version, navigator)
}

/** The person's own stars, for the accounts they connected. */
@Composable
private fun RateButton(app: TribuneApp, title: Title) {
    val hub = app.tracking
    val state by hub.state.collectAsStateWithLifecycle()
    var isOpen by remember { mutableStateOf(false) }
    val tracked by produceState<Tracked?>(null, title.id) { value = app.tracked(title) }
    val known = tracked ?: return
    val opinion = state.opinion(known)
    if (opinion.isEmpty && state.clients.isEmpty()) return
    val stars = opinion.score?.let { (it + 1) / 2 }
    ActionButton(if (stars == null) stringResource(R.string.rating_rate) else stringResource(R.string.rating_mine, stars), { isOpen = true }, Modifier.remembersFocus("rate"), if (opinion.liked) Icons.heart else if (stars != null) Icons.star else Icons.starOutline)
    if (isOpen) RatingSheet(hub, known) { isOpen = false }
}

@Composable
private fun EpisodeLine(app: TribuneApp, episode: Title, navigator: Navigator, onPlay: () -> Unit) {
    Pressable(onPlay, Modifier.fillMaxWidth().padding(horizontal = LocalMetrics.current.margin, vertical = 6.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.width(132.dp).aspectRatio(16f / 9f).clip(androidx.compose.foundation.shape.RoundedCornerShape(8.dp))) {
                    Artwork(episode.still, 132.dp, "", Modifier.fillMaxSize())
                    if (episode.progress > 0) ProgressLine(episode.progress, Modifier.align(Alignment.BottomStart).padding(8.dp).clip(CircleShape))
                }
                Column(Modifier.weight(1f)) {
                    Text(numbered(episode), style = Type.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(episodeState(episode), color = Palette.secondary, style = Type.small)
                }
                DownloadIcon(app, episode, navigator)
            }
            episode.overview?.let { Text(it, color = Palette.secondary, style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis) }
        }
    }
}

/** "3. Lies", or "Episode 3" when nobody gave it a name. */
@Composable
private fun numbered(episode: Title): String = if (episode.name.isEmpty()) episodeName(episode) else listOfNotNull(episode.number?.toString(), episode.name).joinToString(". ")

@Composable
private fun episodeState(episode: Title): String = listOfNotNull(
    duration(episode.runtimeMs).takeIf { episode.runtimeMs > 0 },
    if (episode.positionMs > 0) stringResource(R.string.time_left, duration(episode.remainingMs)) else if (episode.played) stringResource(R.string.watched) else null,
).joinToString(", ")

@Composable
private fun EpisodeRow(app: TribuneApp, episodes: List<Title>, nextUp: Title?, navigator: Navigator) {
    val m = LocalMetrics.current
    val state = rememberLazyListState()
    LaunchedEffect(episodes.firstOrNull()?.id) {
        val place = episodes.indexOfFirst { it.id == nextUp?.id }
        if (place > 0 && state.firstVisibleItemIndex == 0) state.scrollToItem(place)
    }
    Shelf(state = state) {
        items(episodes, key = { it.id }) { episode ->
            Column(Modifier.width(m.wideCard)) {
                Pressable({ navigator.open(Page.Play(episode.id)) }, Modifier.fillMaxWidth().aspectRatio(16f / 9f).remembersFocus("episode:${episode.id}"), label = numbered(episode)) {
                    Artwork(episode.still, m.wideCard, "", Modifier.fillMaxSize())
                    if (episode.progress > 0) ProgressLine(episode.progress, Modifier.align(Alignment.BottomStart).padding(8.dp).clip(CircleShape))
                }
                Spacer(Modifier.height(8.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(numbered(episode), style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(episodeState(episode), color = Palette.secondary, style = Type.small, maxLines = 1)
                    }
                    if (!m.isTv) DownloadIcon(app, episode, navigator)
                }
            }
        }
    }
}

@Composable
private fun People(people: List<Person>, onOpen: (Person) -> Unit) {
    val m = LocalMetrics.current
    Column(Modifier.padding(top = 22.dp)) {
        SectionTitle(stringResource(R.string.cast))
        Shelf {
            items(people, key = { it.id }) { person ->
                Column(Modifier.width(92.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Pressable({ onOpen(person) }, Modifier.size(84.dp).remembersFocus("person:${person.id}"), CircleShape, label = person.name) {
                        Artwork(person.picture, 84.dp, person.name.split(" ").mapNotNull { it.firstOrNull()?.toString() }.take(2).joinToString(""), Modifier.fillMaxSize())
                    }
                    Text(person.name, Modifier.padding(top = 6.dp), style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                    person.role?.let { Text(it, color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center) }
                }
            }
        }
    }
}
