// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.alerts.canBeFollowed
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.Reading
import com.ari1008.tribune.live.ReplayId
import com.ari1008.tribune.live.hour
import com.ari1008.tribune.recording.RecordSheet
import com.ari1008.tribune.recording.rememberNotificationAsk
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalFocusMemory
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.underBar
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import java.time.ZoneId

/** One match or race: how it stands, where to see it, and what happened. */
@Composable
fun MatchPage(app: TribuneApp, first: SportEvent, navigator: Navigator) {
    val m = LocalMetrics.current
    val scene = rememberSportScene(app, navigator)
    val live by app.live.state.collectAsStateWithLifecycle()
    val followed by app.scores.matches.collectAsStateWithLifecycle()
    // From a notification, the match comes without its score.
    var loaded by remember { mutableStateOf(app.sportsHub.state.value.events[first.competitionId]?.firstOrNull { it.id == first.id } ?: first) }
    var recap by remember { mutableStateOf(EventRecap()) }
    /** Null until the guide was searched. */
    var broadcasts by remember { mutableStateOf<List<Broadcast>?>(null) }
    var again by remember { mutableStateOf<List<Pair<Channel, ReplayId>>>(emptyList()) }
    var recording by remember { mutableStateOf<Broadcast?>(null) }
    val resources = LocalResources.current

    val memory = LocalFocusMemory.current
    val isNew = remember { memory?.value == null }
    val play = remember { FocusRequester() }
    // The remote waits on the first team while the guide is searched, then goes to what can be played.
    LaunchedEffect(broadcasts != null) { if (m.isTv && isNew && broadcasts != null) { delay(60); if (memory?.value?.startsWith("team:") != false) runCatching { play.requestFocus() } } }

    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) { owner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
        val competition = loaded.competition ?: return@repeatOnLifecycle
        var asks = false
        while (true) {
            if (asks || loaded.start < System.currentTimeMillis()) fresh(app, loaded, competition)?.let { loaded = it }
            asks = true
            if (loaded.state != EventState.SCHEDULED) quiet { app.sports.recap(loaded, competition) }?.let { recap = it }
            // A match starts moving a little before its hour.
            if (!loaded.isLive && !(loaded.state == EventState.SCHEDULED && loaded.start < System.currentTimeMillis() + 1_800_000)) return@repeatOnLifecycle
            delay(30_000)
        }
    } }
    LaunchedEffect(live.channels, live.guide, live.reading == Reading.NOTHING, loaded.state) {
        app.live.open()
        if (live.reading != Reading.NOTHING) return@LaunchedEffect
        val now = System.currentTimeMillis()
        val found = app.broadcasts.broadcasts(listOf(loaded))
        app.sport.remember(found, listOf(loaded))
        val shown = found[loaded.id].orEmpty()
        broadcasts = shown.worthWatching(now)
        // A copy of the station that keeps its past stands in for one that does not.
        val keepers = HashMap<String, Channel?>()
        val entry = app.sport.shown(loaded.id)
        val known = shown.map { it.channel } + if (shown.isEmpty()) entry?.channels.orEmpty().mapNotNull { id -> live.channels.firstOrNull { it.id == id } } else emptyList()
        for (channel in known) keepers[channel.id] = (listOf(channel) + app.live.copies(channel)).firstOrNull { it.archive != null }
        again = replays(loaded, loaded.name(resources), shown, entry, { id -> known.firstOrNull { it.id == id } }, { keepers[it.id] }, now).distinctBy { it.second }
    }
    recording?.let { RecordSheet(app, it.channel, it.programme, onClose = { recording = null }) }

    val event = scene.hidden.shown(loaded)
    val hides = scene.hidden.hides(loaded)
    val ask = rememberNotificationAsk()
    Column(Modifier.fillMaxSize().underBar()) {
        PageHeader(event.competition?.shownName().orEmpty(), navigator::back)
        PageScroll {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 12.dp, bottom = 24.dp)) {
                item("score") { Scoreboard(scene, event, loaded, hides) }
                val isFollowed = loaded.id in followed
                if (isFollowed || !m.isTv && loaded.canBeFollowed(scene.now)) item("notice") {
                    // Asking for it shows the score there, hidden here or not.
                    ActionButton(stringResource(if (isFollowed) R.string.score_leave else R.string.score_follow), { if (isFollowed) app.scores.leave(loaded.id) else { ask(); app.scores.follow(loaded) } }, Modifier.padding(horizontal = m.margin).padding(top = 12.dp), Icons.bell)
                }
                if (again.isNotEmpty()) {
                    item("again") { Heading(if (event.isLive) R.string.sport_from_start else R.string.sport_again) }
                    itemsIndexed(again, key = { _, it -> "again:${it.second}" }) { i, (channel, replay) ->
                        ActionButton(channel.title, { navigator.open(Page.Play("$replay", reveals = loaded.id)) }, Modifier.padding(horizontal = m.margin, vertical = 4.dp).remembersFocus("again:$i").then(if (i == 0 && !event.isLive) Modifier.focusRequester(play) else Modifier), Icons.replay)
                    }
                }
                if (event.state != EventState.FINISHED) {
                    item("where") { Heading(R.string.sport_where) }
                    val found = broadcasts
                    if (found.isNullOrEmpty()) item("nowhere") { Quiet(when {
                        live.opened && live.source == null -> stringResource(R.string.sport_no_subscription)
                        found == null -> stringResource(R.string.sport_searching)
                        event.networks.isEmpty() -> stringResource(R.string.sport_not_named)
                        else -> stringResource(R.string.sport_announced_on, event.networks.joinToString(", "))
                    }) }
                    else itemsIndexed(found, key = { _, it -> "on:${it.channel.id}:${it.programme.start}" }) { i, b -> BroadcastLine(b, Modifier.remembersFocus("on:$i").then(if (i == 0 && (event.isLive || again.isEmpty())) Modifier.focusRequester(play) else Modifier), { recording = b }) { scene.watch(b.channel) } }
                }
                if (!hides && recap.moments.isNotEmpty()) {
                    item("moments") { Heading(R.string.sport_moments) }
                    itemsIndexed(recap.moments, key = { _, it -> "moment:${it.id}" }) { _, it -> MomentLine(it) }
                }
                if (event.state != EventState.SCHEDULED && (event.home?.periods?.size ?: 0) > 1) item("periods") { Heading(R.string.sport_periods); Periods(event) }
                if (!hides && recap.figures.isNotEmpty()) {
                    item("figures") { Heading(R.string.sport_figures) }
                    itemsIndexed(recap.figures, key = { _, it -> "figure:${it.kind}" }) { _, it -> FigureLine(it) }
                }
                if (event.isRace && event.sides.isNotEmpty()) {
                    item("ranks") { Heading(R.string.sport_classification) }
                    itemsIndexed(event.sides, key = { i, _ -> "rank:$i" }) { i, side ->
                        Row(Modifier.padding(horizontal = m.margin, vertical = 6.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                            Text("${i + 1}", Modifier.width(26.dp), Palette.secondary)
                            TeamLogo(side.team, 22.dp)
                            Text(side.team.name, style = Type.label)
                        }
                    }
                }
            }
        }
    }
}

private suspend fun <T> quiet(work: suspend () -> T): T? = try { work() } catch (e: CancellationException) { throw e } catch (_: Exception) { null }

private suspend fun fresh(app: TribuneApp, event: SportEvent, competition: Competition): SportEvent? {
    val zone = ZoneId.systemDefault()
    val day = dayOf(event.start)
    return quiet { app.sports.events(competition, day.atStartOfDay(zone).toInstant().toEpochMilli(), day.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()) }?.firstOrNull { it.id == event.id }
}

@Composable
private fun Heading(text: Int) = SectionTitle(stringResource(text), Modifier.padding(top = 22.dp, bottom = 8.dp))

@Composable
private fun Quiet(text: String) = Text(text, Modifier.padding(horizontal = LocalMetrics.current.margin), Palette.secondary)

@Composable
private fun Scoreboard(scene: SportScene, event: SportEvent, loaded: SportEvent, hides: Boolean) {
    val m = LocalMetrics.current
    Column(
        Modifier.fillMaxWidth().padding(horizontal = m.margin).background(clubColors(event), RoundedCornerShape(22.dp)).padding(vertical = 22.dp, horizontal = 12.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally,
    ) {
        (event.title ?: event.stage?.text())?.let { Text(it, color = Color.White.copy(alpha = 0.85f), style = Type.label, textAlign = TextAlign.Center) }
        val home = event.home; val away = event.away
        if (home != null && away != null) Row(Modifier.fillMaxWidth().widthIn(max = 720.dp), verticalAlignment = Alignment.CenterVertically) {
            BoardSide(scene, event, home, true)
            Column(Modifier.widthIn(min = 84.dp).padding(horizontal = 12.dp), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
                if (home.score != null && away.score != null) Text("${home.score} – ${away.score}", style = Type.hero, maxLines = 1)
                EventStatus(event, showsDay = true, color = Color.White)
            }
            BoardSide(scene, event, away, false)
        } else {
            event.stage?.takeIf { event.title != null }?.let { Text(it.text(), style = Type.page, textAlign = TextAlign.Center) }
            EventStatus(event, showsDay = true, color = Color.White)
        }
        if (hides) ActionButton(stringResource(R.string.score_show), { scene.app.sport.reveal(loaded.id) }, Modifier.remembersFocus("reveal"), Icons.eye)
    }
}

@Composable
private fun RowScope.BoardSide(scene: SportScene, event: SportEvent, side: SportEvent.Side, isFirst: Boolean) {
    // No source has a page for a player.
    val opens = event.competition?.sport != Sport.TENNIS
    Pressable({ scene.navigator.open(Page.Team(side.team)) }, Modifier.weight(1f).remembersFocus("team:${side.team.id}", first = isFirst && opens), RoundedCornerShape(16.dp), grows = false, enabled = opens) {
        Column(Modifier.fillMaxWidth().padding(8.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
            TeamLogo(side.team, 72.dp)
            Text(side.team.name, color = Color.White, style = Type.label, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun BroadcastLine(broadcast: Broadcast, spot: Modifier, onRecord: () -> Unit, onWatch: () -> Unit) {
    val m = LocalMetrics.current
    Row(Modifier.fillMaxWidth().padding(horizontal = m.margin, vertical = 4.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Pressable(onWatch, spot.weight(1f), RoundedCornerShape(12.dp), grows = false, outlined = false) { focused ->
            val lit = focused && m.isTv
            val soft = if (lit) Color(0xFF55555B) else Palette.secondary
            Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Palette.surface).padding(10.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                BroadcastBadge(broadcast, 0, soft)
                Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
                    Text(broadcast.channel.title, color = if (lit) Palette.onWhite else Palette.text, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    val p = broadcast.programme
                    // The hours of an announced one are the match's: this channel's guide does not list it.
                    val about = if (broadcast.origin == Broadcast.Origin.ANNOUNCED) "${stringResource(R.string.sport_announced_here)} · ${hour(p.start)}" else "${p.title} · ${hour(p.start)} – ${hour(p.stop)}"
                    Text(about, color = soft, style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                androidx.compose.material3.Icon(Icons.play, stringResource(R.string.sport_watch), Modifier.size(24.dp), if (lit) Palette.onWhite else Palette.text)
            }
        }
        RoundButton(Icons.record, stringResource(R.string.record), onRecord)
    }
}

@Composable
private fun MomentLine(moment: EventRecap.Moment) {
    val goal = stringResource(if (moment.isRedCard) R.string.sport_red_card else R.string.sport_goal)
    Row(Modifier.fillMaxWidth().padding(horizontal = LocalMetrics.current.margin, vertical = 6.dp), Arrangement.spacedBy(10.dp, if (moment.isHome) Alignment.Start else Alignment.End), Alignment.CenterVertically) {
        Text(moment.clock, color = Palette.secondary, style = Type.small)
        if (moment.isRedCard) Box(Modifier.width(11.dp).height(15.dp).background(Palette.live, RoundedCornerShape(2.dp)).semantics { contentDescription = goal })
        else Box(Modifier.size(12.dp).background(Color.White, CircleShape).semantics { contentDescription = goal })
        Text(moment.player.orEmpty(), style = Type.label)
    }
}

@Composable
private fun Periods(event: SportEvent) {
    Column(Modifier.fillMaxWidth().padding(horizontal = LocalMetrics.current.margin), Arrangement.spacedBy(8.dp)) {
        event.sides.take(2).forEach { side ->
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(side.team.shortName, Modifier.weight(1f), style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                side.periods.forEach { Text(it, Modifier.width(38.dp), Palette.secondary, textAlign = TextAlign.Center) }
                if (event.competition?.sport != Sport.TENNIS) Text(side.score.orEmpty(), Modifier.width(46.dp), style = Type.label, textAlign = TextAlign.End)
            }
        }
    }
}

@Composable
private fun FigureLine(figure: EventRecap.Figure) {
    Row(Modifier.fillMaxWidth().padding(horizontal = LocalMetrics.current.margin, vertical = 5.dp).widthIn(max = 720.dp)) {
        Text(figure.home, Modifier.width(84.dp), style = Type.label)
        Text(stringResource(figure.kind.title), Modifier.weight(1f), Palette.secondary, textAlign = TextAlign.Center)
        Text(figure.away, Modifier.width(84.dp), style = Type.label, textAlign = TextAlign.End)
    }
}

private val EventRecap.Kind.title: Int get() = when (this) {
    EventRecap.Kind.POSSESSION -> R.string.figure_possession
    EventRecap.Kind.SHOTS -> R.string.figure_shots
    EventRecap.Kind.SHOTS_ON_TARGET -> R.string.figure_shots_on_target
    EventRecap.Kind.CORNERS -> R.string.figure_corners
    EventRecap.Kind.FOULS -> R.string.figure_fouls
    EventRecap.Kind.YELLOW_CARDS -> R.string.figure_yellow_cards
    EventRecap.Kind.RED_CARDS -> R.string.figure_red_cards
    EventRecap.Kind.FIELD_GOALS -> R.string.figure_field_goals
    EventRecap.Kind.THREE_POINTS -> R.string.figure_three_points
    EventRecap.Kind.FREE_THROWS -> R.string.figure_free_throws
    EventRecap.Kind.REBOUNDS -> R.string.figure_rebounds
    EventRecap.Kind.ASSISTS -> R.string.figure_assists
    EventRecap.Kind.STEALS -> R.string.figure_steals
    EventRecap.Kind.BLOCKS -> R.string.figure_blocks
    EventRecap.Kind.TURNOVERS -> R.string.figure_turnovers
    EventRecap.Kind.TOTAL_YARDS -> R.string.figure_total_yards
    EventRecap.Kind.PASSING_YARDS -> R.string.figure_passing_yards
    EventRecap.Kind.RUSHING_YARDS -> R.string.figure_rushing_yards
    EventRecap.Kind.FIRST_DOWNS -> R.string.figure_first_downs
}
