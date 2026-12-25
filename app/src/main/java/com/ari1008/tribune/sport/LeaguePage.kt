// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.ChipRow
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Switch
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.underBar
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

private suspend fun <T> quiet(work: suspend () -> T): T? = try { work() } catch (e: CancellationException) { throw e } catch (_: Exception) { null }

private enum class Part(val title: Int) { MATCHES(R.string.sport_matches), TABLE(R.string.sport_table), TEAMS(R.string.sport_teams) }

private fun LazyListScope.reading() = item("reading") { Box(Modifier.fillMaxWidth().padding(32.dp), Alignment.Center) { CircularProgressIndicator(color = Palette.progress, trackColor = Palette.track) } }
private fun LazyListScope.words(key: String, text: Int) = item(key) { Text(stringResource(text), Modifier.padding(horizontal = LocalMetrics.current.margin, vertical = 16.dp), Palette.secondary) }
private fun LazyListScope.heading(key: String, text: Int) = item(key) { SectionTitle(stringResource(text), Modifier.padding(top = 20.dp, bottom = 6.dp)) }

/** A competition: its matches around today, its table and its teams. */
@Composable
fun LeaguePage(app: TribuneApp, id: String, navigator: Navigator) {
    val competition = Competition.of(id) ?: return
    val m = LocalMetrics.current
    val scene = rememberSportScene(app, navigator)
    var part by rememberSaveable { mutableStateOf(Part.MATCHES) }
    /** The table tells who won last, so it waits for a press while scores are hidden. */
    var showsTable by rememberSaveable { mutableStateOf(false) }
    var events by remember { mutableStateOf<List<SportEvent>?>(null) }
    var broadcasts by remember { mutableStateOf<Map<String, List<Broadcast>>>(emptyMap()) }
    var tables by remember { mutableStateOf<List<StandingsTable>>(emptyList()) }
    var teams by remember { mutableStateOf<List<SportTeam>>(emptyList()) }
    LaunchedEffect(id) {
        launch { tables = quiet { app.sports.standings(competition) }.orEmpty() }
        launch { teams = quiet { app.sports.teams(competition) }.orEmpty() }
        val now = System.currentTimeMillis()
        // Boards read day by day would cost one request for each.
        val (from, until) = if (competition.sport.isDaily) now - 4 * DAY to now + 7 * DAY else now - 30 * DAY to now + 45 * DAY
        val found = quiet { app.sports.events(competition, from, until) }.orEmpty() + if (competition.source == SportSource.GuideOnly) { app.live.open(); app.broadcasts.airings(competition, now, 8) } else emptyList()
        events = found
        broadcasts = app.broadcasts.broadcasts(found)
    }
    val parts = listOfNotNull(Part.MATCHES, Part.TABLE.takeIf { tables.isNotEmpty() }, Part.TEAMS.takeIf { teams.isNotEmpty() })
    Column(Modifier.fillMaxSize().underBar()) {
        Row(Modifier.padding(end = m.margin), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) { PageHeader(competition.shownName(), navigator::back) }
            FollowButton(scene.follows.has(competition), Modifier.remembersFocus("follow", first = true)) { app.sport.toggle(competition) }
        }
        ChipRow(parts, part, { stringResource(it.title) }, { it.name }, Modifier.padding(vertical = 10.dp)) { part = it }
        PageScroll {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
                when (part) {
                    Part.MATCHES -> {
                        val coming = events.orEmpty().filter { it.state != EventState.FINISHED }.take(40)
                        val results = events.orEmpty().filter { it.state == EventState.FINISHED }.asReversed().take(40)
                        if (events == null) reading() else if (coming.isEmpty() && results.isEmpty()) words("none", R.string.sport_no_weeks)
                        if (coming.isNotEmpty()) { heading("coming", R.string.sport_coming); eventRows(scene, coming, broadcasts, "coming", m.isPhone, showsDay = true) }
                        if (results.isNotEmpty()) { heading("results", R.string.sport_results); eventRows(scene, results, broadcasts, "results", m.isPhone, showsDay = true) }
                    }
                    Part.TABLE -> if (scene.hidden.isOn && !showsTable) item("hidden") {
                        Column(Modifier.fillMaxWidth().padding(32.dp), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally) {
                            Text(stringResource(R.string.sport_table_hidden), color = Palette.secondary, textAlign = TextAlign.Center)
                            ActionButton(stringResource(R.string.sport_table_show), { showsTable = true }, icon = Icons.eye, main = true)
                        }
                    } else tables.forEachIndexed { t, table ->
                        if (table.name.isNotEmpty()) item("table:$t") { SectionTitle(table.name, Modifier.padding(top = 18.dp, bottom = 6.dp)) }
                        items(table.rows.size, key = { "row:$t:$it" }) { TableLine(table.rows[it], opens = competition.sport != Sport.MOTORSPORT) { team -> navigator.open(Page.Team(team)) } }
                    }
                    Part.TEAMS -> pairs(teams, m.isPhone, { "team:${it.id}" }) { team, _ -> TeamLine(scene, team) }
                }
            }
        }
    }
}

@Composable
private fun TeamLine(scene: SportScene, team: SportTeam, spot: Modifier = Modifier) =
    FollowLine(team.name, { TeamLogo(team, 26.dp) }, scene.follows.has(team), spot, { scene.app.sport.toggle(team) }) { scene.navigator.open(Page.Team(team)) }

@Composable
private fun TableLine(row: StandingsTable.Row, opens: Boolean, onOpen: (SportTeam) -> Unit) {
    val m = LocalMetrics.current
    Pressable({ if (opens) onOpen(row.team) }, Modifier.fillMaxWidth().padding(horizontal = m.margin - 8.dp), RoundedCornerShape(10.dp), grows = false, outlined = false) { focused ->
        val lit = focused && m.isTv
        val ink = if (lit) Palette.onWhite else Palette.text
        val soft = if (lit) Color(0xFF55555B) else Palette.secondary
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Color.Transparent).padding(horizontal = 8.dp, vertical = 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Text("${row.rank}", Modifier.width(26.dp), soft, style = Type.small)
            TeamLogo(row.team, 22.dp)
            Text(row.team.shortName, Modifier.weight(1f), ink, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            row.record?.let { Text(it, color = soft, style = Type.small, maxLines = 1) }
            row.difference?.let { Text(it, Modifier.width(48.dp), soft, style = Type.small, textAlign = TextAlign.End, maxLines = 1) }
            Text(row.points.orEmpty(), Modifier.width(48.dp), ink, style = Type.label, textAlign = TextAlign.End, maxLines = 1)
        }
    }
}

/** A team: its next match, those after, and its results. */
@Composable
fun TeamPage(app: TribuneApp, team: SportTeam, navigator: Navigator) {
    val m = LocalMetrics.current
    val scene = rememberSportScene(app, navigator)
    var events by remember { mutableStateOf<List<SportEvent>?>(null) }
    var broadcasts by remember { mutableStateOf<Map<String, List<Broadcast>>>(emptyMap()) }
    var ranking by remember { mutableStateOf<Pair<String, Int>?>(null) }
    val leagueName = team.competition?.shownName().orEmpty()
    LaunchedEffect(team) {
        val competition = team.competition
        if (competition == null) { events = emptyList(); return@LaunchedEffect }
        launch {
            val tables = quiet { app.sports.standings(competition) }.orEmpty()
            ranking = tables.firstNotNullOfOrNull { table -> table.rows.firstOrNull { it.team == team }?.let { table.name to it.rank } }
        }
        app.live.open()
        val found = quiet { app.sports.schedule(team, competition) }.orEmpty()
        events = found
        broadcasts = app.broadcasts.broadcasts(found)
    }
    Column(Modifier.fillMaxSize().underBar()) {
        if (!m.isTv) PageHeader("", navigator::back)
        PageScroll {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 10.dp, bottom = 24.dp)) {
                item("team") {
                    Row(Modifier.fillMaxWidth().padding(horizontal = m.margin).background(Brush.verticalGradient(listOf(team.shade, team.shade.copy(alpha = 0.6f))), RoundedCornerShape(22.dp)).padding(18.dp), Arrangement.spacedBy(18.dp), Alignment.CenterVertically) {
                        TeamLogo(team, 84.dp)
                        Column(Modifier.weight(1f), Arrangement.spacedBy(8.dp)) {
                            Text(team.name, style = Type.page, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            ranking?.takeIf { !scene.hidden.isOn }?.let { (table, rank) -> Text(stringResource(R.string.sport_rank, rank, table.ifEmpty { leagueName }), style = Type.label) }
                            val isFollowed = scene.follows.has(team)
                            ActionButton(stringResource(if (isFollowed) R.string.sport_following else R.string.sport_follow), { app.sport.toggle(team) }, Modifier.remembersFocus("follow", first = true), if (isFollowed) Icons.star else Icons.starOutline)
                        }
                    }
                }
                val coming = events.orEmpty().filter { it.state == EventState.SCHEDULED || it.isLive }
                val results = events.orEmpty().filter { it.state == EventState.FINISHED }.asReversed().take(15)
                if (events == null) reading() else if (events!!.isEmpty()) words("none", R.string.sport_no_team_matches)
                if (coming.isNotEmpty()) { heading("next", R.string.sport_next); eventRows(scene, coming.take(1), broadcasts, "next", isPhone = true, showsDay = true) }
                if (coming.size > 1) { heading("coming", R.string.sport_coming); eventRows(scene, coming.drop(1).take(10), broadcasts, "coming", m.isPhone, showsDay = true) }
                if (results.isNotEmpty()) { heading("results", R.string.sport_results); eventRows(scene, results, broadcasts, "results", m.isPhone, showsDay = true) }
            }
        }
    }
}

/** What is followed, and everything that can be. */
@Composable
fun SportBrowsePage(app: TribuneApp, navigator: Navigator) {
    val m = LocalMetrics.current
    val scene = rememberSportScene(app, navigator)
    Column(Modifier.fillMaxSize().underBar()) {
        PageHeader(stringResource(R.string.sport_browse), navigator::back)
        PageScroll {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 8.dp, bottom = 24.dp)) {
                if (scene.follows.teams.isEmpty()) words("how", R.string.sport_how)
                else { heading("mine", R.string.sport_my_teams); pairs(scene.follows.teams, m.isPhone, { "mine:${it.id}" }) { team, i -> TeamLine(scene, team, Modifier.remembersFocus("mine:$i", first = i == 0)) } }
                item("hide") { Box(Modifier.padding(horizontal = m.margin, vertical = 10.dp)) { Switch(stringResource(R.string.scores_hide), stringResource(R.string.scores_hide_about), scene.hidden.isOn, onChange = app.sport::hideScores) } }
                // A TV shows no notification.
                if (!m.isTv) item("alerts") { ActionButton(stringResource(R.string.alerts), { navigator.open(Page.Alerts) }, Modifier.padding(horizontal = m.margin), Icons.bell) }
                for (sport in Sport.entries) {
                    heading("sport:$sport", sport.title)
                    pairs(Competition.all.filter { it.sport == sport }, m.isPhone, { "league:${it.id}" }) { competition, _ ->
                        FollowLine(competition.shownName(), null, scene.follows.has(competition), Modifier.remembersFocus("league:${competition.id}", first = scene.follows.teams.isEmpty() && competition == Competition.all[0]), { app.sport.toggle(competition) }) { navigator.open(Page.League(competition.id)) }
                    }
                }
            }
        }
    }
}
