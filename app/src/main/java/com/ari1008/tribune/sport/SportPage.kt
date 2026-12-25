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
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.Reading
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.underBar
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle

/** The sport of a day: the followed teams first, then every competition. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SportPage(app: TribuneApp, navigator: Navigator) {
    val m = LocalMetrics.current
    val hub = app.sportsHub
    val state by hub.state.collectAsStateWithLifecycle()
    val live by app.live.state.collectAsStateWithLifecycle()
    val scene = rememberSportScene(app, navigator)
    var day by rememberSaveable { mutableLongStateOf(LocalDate.now().toEpochDay()) }
    var sport by rememberSaveable { mutableStateOf<Sport?>(null) }
    val scope = rememberCoroutineScope()
    var pulled by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) { app.live.open() }
    LaunchedEffect(day) { hub.show(LocalDate.ofEpochDay(day)) }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) { owner.repeatOnLifecycle(Lifecycle.State.RESUMED) { while (true) { delay(30_000); hub.refreshLive() } } }
    LaunchedEffect(live.channels, live.guide, live.reading == Reading.NOTHING) { if (live.reading == Reading.NOTHING) hub.findBroadcasts() }

    val highlights = remember(state, scene.follows, sport) { state.highlights(scene.follows, sport) }
    val sections = remember(state, scene.follows, sport) { state.sections(sport, scene.follows) }
    val turn = { app.sport.hideScores(!scene.hidden.isOn) }
    val list = @Composable {
        PageScroll {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
                item("days") { DayStrip(day) { day = it } }
                item("sports") {
                    Shelf(gap = 8.dp, vertical = 8.dp) {
                        if (m.isTv) {
                            item("browse") { Chip(stringResource(R.string.sport_browse), false, { navigator.open(Page.SportBrowse) }, Modifier.remembersFocus("browse"), Icons.star) }
                            item("hide") { Chip(stringResource(if (scene.hidden.isOn) R.string.scores_show else R.string.scores_hide), false, turn, icon = if (scene.hidden.isOn) Icons.eye else Icons.eyeOff) }
                        }
                        item("all") { Chip(stringResource(R.string.sport_all), sport == null, { sport = null }) }
                        items(Sport.entries, key = { it.name }) { Chip(stringResource(it.title), sport == it, { sport = it }) }
                    }
                }
                if (highlights.isNotEmpty()) item("you") {
                    Column(Modifier.padding(top = 10.dp)) {
                        SectionTitle(stringResource(R.string.sport_for_you))
                        Shelf { items(highlights, key = { it.id }) { EventCard(scene, it, state.broadcasts[it.id].orEmpty(), Modifier.remembersFocus("card:${it.id}")) } }
                    }
                }
                for (section in sections) {
                    val competition = section.competition
                    item("title:${competition.id}") {
                        Row(Modifier.fillMaxWidth().padding(start = m.margin - 8.dp, end = m.margin, top = 16.dp, bottom = 2.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                            Pressable({ navigator.open(Page.League(competition.id)) }, Modifier.remembersFocus("league:${competition.id}"), grows = false) {
                                Row(Modifier.padding(8.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
                                    Text(competition.shownName(), style = Type.section, maxLines = 1)
                                    Icon(Icons.chevron, null, Modifier.size(20.dp), Palette.secondary)
                                }
                            }
                            Box(Modifier.weight(1f))
                            FollowButton(scene.follows.has(competition)) { app.sport.toggle(competition) }
                        }
                    }
                    eventRows(scene, section.events, state.broadcasts, competition.id, m.isPhone)
                }
                if (state.isLoading) item("reading") { Box(Modifier.fillMaxWidth().padding(24.dp), Alignment.Center) { CircularProgressIndicator(Modifier.size(28.dp), Palette.progress, trackColor = Palette.track) } }
                else if (sections.isEmpty()) item("none") {
                    Column(Modifier.fillMaxWidth().padding(40.dp), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
                        Text(stringResource(R.string.sport_nothing), style = Type.section)
                        Text(stringResource(R.string.sport_nothing_about), color = Palette.secondary)
                    }
                }
                val resources = app.resources
                val missing = Competition.all.filter { it.id in state.failed && (sport == null || it.sport == sport) }
                if (missing.isNotEmpty()) item("missing") { Text(stringResource(R.string.sport_no_answer, missing.joinToString(", ") { it.name.say(resources) }), Modifier.padding(horizontal = m.margin, vertical = 16.dp), Palette.secondary, style = Type.small) }
            }
        }
    }
    Column(Modifier.fillMaxSize().underBar()) {
        if (!m.isTv) Row(Modifier.fillMaxWidth().padding(horizontal = m.margin).padding(bottom = 6.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Text(stringResource(R.string.sport), Modifier.weight(1f), style = Type.page)
            RoundButton(if (scene.hidden.isOn) Icons.eyeOff else Icons.eye, stringResource(if (scene.hidden.isOn) R.string.scores_show else R.string.scores_hide), turn)
            RoundButton(Icons.star, stringResource(R.string.sport_browse), { navigator.open(Page.SportBrowse) })
        }
        if (m.isTv) list() else PullToRefreshBox(pulled, { pulled = true; scope.launch { hub.show(LocalDate.ofEpochDay(day)); pulled = false } }, Modifier.fillMaxSize()) { list() }
    }
}

/** From three days ago to ten days ahead. */
@Composable
private fun DayStrip(day: Long, onPick: (Long) -> Unit) {
    val today = LocalDate.now().toEpochDay()
    val locale = LocalConfiguration.current.locales[0]
    val list = rememberLazyListState(initialFirstVisibleItemIndex = ((day - today).toInt() + 2).coerceIn(0, 13))
    Shelf(state = list, gap = 6.dp, vertical = 2.dp) {
        items((-3L..10L).toList(), key = { it }) { i ->
            val date = LocalDate.ofEpochDay(today + i)
            val isOn = today + i == day
            val spoken = date.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL).withLocale(locale))
            Pressable({ onPick(today + i) }, Modifier.remembersFocus("day:$i", first = isOn), RoundedCornerShape(12.dp), grows = false, label = spoken) { focused ->
                val white = if (LocalMetrics.current.isTv) focused else isOn
                val ink = if (white) Palette.onWhite else Palette.text
                Column(Modifier.width(72.dp).height(52.dp).background(if (white) Color.White else if (isOn) Palette.raised else Color.Transparent), Arrangement.Center, Alignment.CenterHorizontally) {
                    Text(if (i == 0L) stringResource(R.string.sport_today) else date.dayOfWeek.getDisplayName(TextStyle.SHORT, locale), color = ink, style = Type.small, maxLines = 1)
                    Text("${date.dayOfMonth}", color = ink, style = Type.section)
                }
            }
        }
    }
}
