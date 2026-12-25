// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.EVERY_CHANNEL
import com.ari1008.tribune.live.LiveBadge
import com.ari1008.tribune.live.Logo
import com.ari1008.tribune.live.hour
import com.ari1008.tribune.live.rememberNow
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus
import java.util.Date
import java.util.Locale

/** What every page of sport needs to draw a match and act on it. */
class SportScene(val app: TribuneApp, val navigator: Navigator, val hidden: HiddenScores, val follows: Follows, val now: Long) {
    fun open(event: SportEvent) = navigator.open(Page.Match(event))
    fun watch(channel: Channel) = navigator.open(Page.Watch(channel.id, channel.group ?: EVERY_CHANNEL))
    /** Shows one score, or hides it again. */
    fun turn(event: SportEvent) = if (hidden.hides(event)) app.sport.reveal(event.id) else app.sport.hideAgain(event.id)
    fun canTurn(event: SportEvent) = hidden.isOn && (event.isLive || event.state == EventState.FINISHED)
}

@Composable
fun rememberSportScene(app: TribuneApp, navigator: Navigator): SportScene {
    val hidden by app.sport.scores.collectAsStateWithLifecycle()
    val follows by app.sport.follows.collectAsStateWithLifecycle()
    val now by rememberNow()
    return SportScene(app, navigator, hidden, follows, now)
}

@Composable
fun Label.text(): String = say(LocalResources.current)
@Composable
fun SportEvent.shownName(): String = name(LocalResources.current)
@Composable
fun Competition.shownName(): String = name.text()

/** A crest is drawn on the page itself: dark ones keep a light halo behind them. */
@Composable
fun TeamLogo(team: SportTeam?, size: Dp, modifier: Modifier = Modifier) {
    var failed by remember(team?.logo) { mutableStateOf(team?.logo == null) }
    Box(modifier.size(size), Alignment.Center) {
        if (failed) Icon(Icons.shield, null, Modifier.size(size * 0.8f), Palette.track)
        else AsyncImage(ImageRequest.Builder(LocalContext.current).data(team?.logo).size(256).build(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit, onError = { failed = true })
    }
}

val SportTeam.shade: Color get() = tint?.let { (r, g, b) -> Color(r, g, b) } ?: Color(0xFF333336)

fun clubColors(event: SportEvent): Brush =
    Brush.linearGradient(listOf(event.home?.team?.shade ?: Color(0xFF333336), Color(0xFF1A1A1C), event.away?.team?.shade ?: Color(0xFF333336)))

/** "Sat 26 Dec", as the language orders it. */
@Composable
fun shortDay(time: Long): String {
    val locale: Locale = LocalConfiguration.current.locales[0]
    return DateFormat.format(DateFormat.getBestDateTimePattern(locale, "EEEdMMM"), Date(time)).toString()
}

/** The clock of a live event, the hour of a coming one, or how it stands. */
@Composable
fun EventStatus(event: SportEvent, showsDay: Boolean = false, color: Color = Palette.secondary) {
    val time = if (event.hasTime) hour(event.start) else ""
    when (event.state) {
        EventState.LIVE -> if (event.clock == null) LiveBadge() else Text(event.clock.text(), color = Palette.progress, style = Type.small, fontWeight = FontWeight.Bold)
        EventState.FINISHED -> Text(if (showsDay) shortDay(event.start) else stringResource(R.string.sport_finished), color = color, style = Type.small)
        EventState.POSTPONED -> Text(stringResource(R.string.sport_postponed), color = color, style = Type.small)
        EventState.SCHEDULED -> Text(if (showsDay) "${shortDay(event.start)} $time".trim() else time, color = color, style = Type.small)
    }
}

/** The channel, its language, and how many more there are. */
@Composable
fun BroadcastBadge(broadcast: Broadcast, more: Int, soft: Color) {
    Column(Modifier.width(48.dp), Arrangement.spacedBy(2.dp), Alignment.CenterHorizontally) {
        Logo(broadcast.channel, null, 36.dp)
        val words = listOfNotNull(broadcast.language?.label, if (more > 0) "+$more" else null).joinToString(" ")
        if (words.isNotEmpty()) Text(words, color = soft, style = Type.small, maxLines = 1)
    }
}

/** A press plays a live match; the button beside it opens its page. Of any other, a press opens the page. */
@Composable
fun EventRow(scene: SportScene, loaded: SportEvent, broadcasts: List<Broadcast>, modifier: Modifier = Modifier, showsDay: Boolean = false, spot: Modifier = Modifier) {
    val event = scene.hidden.shown(loaded)
    val channel = loaded.liveChannel(broadcasts, scene.now)
    val tv = LocalMetrics.current.isTv
    Row(modifier.fillMaxWidth(), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
        Pressable({ if (channel != null) scene.watch(channel) else scene.open(loaded) }, spot.weight(1f), RoundedCornerShape(12.dp), grows = false, outlined = false, onLongClick = if (scene.canTurn(loaded)) ({ scene.turn(loaded) }) else null) { focused ->
            val lit = focused && tv
            val ink = if (lit) Palette.onWhite else Palette.text
            val soft = if (lit) Color(0xFF55555B) else Palette.secondary
            Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Palette.surface).padding(horizontal = 12.dp, vertical = 10.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                Box(Modifier.width(62.dp)) { EventStatus(event, showsDay, soft) }
                val home = event.home; val away = event.away
                Column(Modifier.weight(1f), Arrangement.spacedBy(5.dp)) {
                    if (home != null && away != null) {
                        if (event.title != null) Text(event.title, color = soft, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        // Only a loser fades: a draw has none.
                        val hasWinner = event.sides.any { it.isWinner }
                        SideLine(home, if (hasWinner && !home.isWinner) soft else ink)
                        SideLine(away, if (hasWinner && !away.isWinner) soft else ink)
                    } else {
                        Text(event.title.orEmpty(), color = ink, style = Type.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        event.stage?.let { Text(it.text(), color = soft, style = Type.small, maxLines = 1) }
                    }
                }
                if (scene.hidden.hides(loaded)) Icon(Icons.eyeOff, stringResource(R.string.score_hidden), Modifier.size(18.dp), soft)
                (broadcasts.firstOrNull { it.channel.id == channel?.id } ?: broadcasts.firstOrNull())?.let { BroadcastBadge(it, broadcasts.size - 1, soft) }
                if (channel != null) Icon(Icons.play, stringResource(R.string.sport_watch), Modifier.size(22.dp), ink)
            }
        }
        if (channel != null) RoundButton(Icons.info, stringResource(R.string.sport_details), { scene.open(loaded) }, size = 40.dp)
    }
}

@Composable
private fun SideLine(side: SportEvent.Side, ink: Color) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        TeamLogo(side.team, 20.dp)
        Text(side.team.shortName, Modifier.weight(1f), ink, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
        side.score?.let { Text(it, color = ink, style = Type.label) }
    }
}

/** Matches one under the other, two by two where there is room. */
fun LazyListScope.eventRows(scene: SportScene, events: List<SportEvent>, broadcasts: Map<String, List<Broadcast>>, key: String, isPhone: Boolean, showsDay: Boolean = false, startsPage: Boolean = false) {
    val rows = events.chunked(if (isPhone) 1 else 2)
    items(rows.size, key = { "$key:${rows[it][0].id}" }) { i ->
        Row(Modifier.fillMaxWidth().padding(horizontal = LocalMetrics.current.margin, vertical = 4.dp), Arrangement.spacedBy(12.dp)) {
            rows[i].forEachIndexed { j, event ->
                EventRow(scene, event, broadcasts[event.id].orEmpty(), Modifier.weight(1f), showsDay, Modifier.remembersFocus("event:${event.id}", first = startsPage && i == 0 && j == 0))
            }
            if (rows[i].size == 1 && !isPhone) Spacer(Modifier.weight(1f))
        }
    }
}

/** A followed match, in its clubs' colors. */
@Composable
fun EventCard(scene: SportScene, loaded: SportEvent, broadcasts: List<Broadcast>, spot: Modifier = Modifier) {
    val event = scene.hidden.shown(loaded)
    val channel = loaded.liveChannel(broadcasts, scene.now)
    Box {
        Pressable({ if (channel != null) scene.watch(channel) else scene.open(loaded) }, spot.width(290.dp).height(172.dp), RoundedCornerShape(18.dp), onLongClick = if (scene.canTurn(loaded)) ({ scene.turn(loaded) }) else null) {
            Column(Modifier.fillMaxSize().background(clubColors(event)).padding(14.dp), Arrangement.SpaceBetween, Alignment.CenterHorizontally) {
                Text(event.competition?.shownName().orEmpty(), Modifier.padding(horizontal = 36.dp), Color.White.copy(alpha = 0.85f), style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val home = event.home; val away = event.away
                if (home != null && away != null) Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    CardSide(home)
                    Column(Modifier.widthIn(min = 70.dp), Arrangement.spacedBy(3.dp), Alignment.CenterHorizontally) {
                        if (home.score != null && away.score != null) Text("${home.score} – ${away.score}", style = Type.page, maxLines = 1)
                        else if (scene.hidden.hides(loaded)) Icon(Icons.eyeOff, stringResource(R.string.score_hidden), Modifier.size(22.dp), Color.White)
                        EventStatus(event, color = Color.White)
                    }
                    CardSide(away)
                } else {
                    Text(event.shownName(), style = Type.section, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    EventStatus(event, color = Color.White)
                }
                val shown = (channel ?: broadcasts.firstOrNull()?.channel)?.title
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (channel != null) Icon(Icons.play, null, Modifier.size(16.dp), Color.White)
                    Text(shown ?: stringResource(R.string.sport_no_channel), color = Color.White.copy(alpha = if (shown == null) 0.7f else 1f), style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        if (channel != null) RoundButton(Icons.info, stringResource(R.string.sport_details), { scene.open(loaded) }, Modifier.align(Alignment.TopEnd).padding(6.dp), size = 36.dp, tint = Color(0x55000000))
    }
}

@Composable
private fun RowScope.CardSide(side: SportEvent.Side) {
    Column(Modifier.weight(1f), Arrangement.spacedBy(5.dp), Alignment.CenterHorizontally) {
        TeamLogo(side.team, 46.dp)
        Text(side.team.shortName, color = Color.White, style = Type.small, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
    }
}

@Composable
fun FollowButton(isFollowed: Boolean, spot: Modifier = Modifier, onClick: () -> Unit) {
    RoundButton(if (isFollowed) Icons.star else Icons.starOutline, stringResource(if (isFollowed) R.string.sport_unfollow else R.string.sport_follow), onClick, spot, size = 40.dp)
}

/** A line that opens something, with a star at its end. */
@Composable
fun FollowLine(name: String, logo: (@Composable () -> Unit)?, isFollowed: Boolean, spot: Modifier = Modifier, onFollow: () -> Unit, onOpen: () -> Unit) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
        Pressable(onOpen, spot.weight(1f), RoundedCornerShape(12.dp), grows = false, outlined = false) { focused ->
            val lit = focused && LocalMetrics.current.isTv
            Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Palette.surface).padding(horizontal = 12.dp, vertical = 11.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                logo?.invoke()
                Text(name, color = if (lit) Palette.onWhite else Palette.text, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        FollowButton(isFollowed, onClick = onFollow)
    }
}

/** Lines two by two where there is room. */
fun <T> LazyListScope.pairs(list: List<T>, isPhone: Boolean, key: (T) -> String, line: @Composable (T, Int) -> Unit) {
    val rows = list.chunked(if (isPhone) 1 else 2)
    items(rows.size, key = { key(rows[it][0]) }) { i ->
        Row(Modifier.fillMaxWidth().padding(horizontal = LocalMetrics.current.margin, vertical = 4.dp), Arrangement.spacedBy(16.dp)) {
            rows[i].forEachIndexed { j, one -> Box(Modifier.weight(1f)) { line(one, i * 2 + j) } }
            if (rows[i].size == 1 && !isPhone) Spacer(Modifier.weight(1f))
        }
    }
}
