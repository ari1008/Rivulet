// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.music

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Song
import com.ari1008.tribune.player.ScrubBar
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.remembersFocus

private enum class Beside { COVER, LYRICS, QUEUE }

/** The song that plays, whole screen: its cover, its words or what comes after it. */
@Composable
fun PlayingPage(app: TribuneApp, navigator: Navigator) {
    val music = app.music
    val song = music.song
    if (song == null) { LaunchedEffect(Unit) { navigator.back() }; return }
    var beside by rememberSaveable { mutableStateOf(Beside.COVER) }
    var asking by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxSize().safeDrawingPadding()) {
        BoxWithConstraints(Modifier.fillMaxSize().padding(horizontal = LocalMetrics.current.margin)) {
            val side = maxHeight * 0.42f
            val pane = @Composable { modifier: Modifier -> Box(modifier) { if (beside == Beside.LYRICS) Lyrics(app) else Queue(app, navigator) } }
            if (maxWidth > maxHeight) Row(Modifier.fillMaxSize().padding(top = 56.dp, bottom = 16.dp), Arrangement.spacedBy(36.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
                Column(Modifier.widthIn(max = 460.dp).weight(1f, fill = false), Arrangement.spacedBy(16.dp), Alignment.CenterHorizontally) {
                    Cover(song.picture, Modifier.size(side).clip(RoundedCornerShape(14.dp)))
                    Controls(app, song, beside, { beside = it }) { asking = true }
                }
                if (beside != Beside.COVER) pane(Modifier.weight(1f).fillMaxHeight())
            } else Column(Modifier.fillMaxSize().padding(top = 60.dp, bottom = 16.dp), Arrangement.spacedBy(22.dp), Alignment.CenterHorizontally) {
                if (beside == Beside.COVER) Box(Modifier.weight(1f), Alignment.Center) { Cover(song.picture, Modifier.widthIn(max = 460.dp).aspectRatio(1f, matchHeightConstraintsFirst = false).clip(RoundedCornerShape(14.dp))) }
                else pane(Modifier.weight(1f).fillMaxWidth())
                Controls(app, song, beside, { beside = it }) { asking = true }
            }
        }
        Row(Modifier.fillMaxWidth().padding(12.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            if (LocalMetrics.current.isTv) Box(Modifier) else RoundButton(Icons.down, stringResource(R.string.back), navigator::back)
            RoundButton(Icons.close, stringResource(R.string.music_stop), music::stop)
        }
    }
    if (asking) SongSheet(app, song, navigator) { asking = false }
}

@Composable
private fun Controls(app: TribuneApp, song: Song, beside: Beside, onBeside: (Beside) -> Unit, onMore: () -> Unit) {
    val music = app.music
    val error = music.error
    Column(Modifier.widthIn(max = 460.dp).fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally) {
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(song.name, style = Type.section, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(if (error != null) explain(error) else listOfNotNull(song.artist, song.album).joinToString(" · "), color = Palette.secondary, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Toggle(Icons.heart, stringResource(if (song.favorite) R.string.music_unlike else R.string.music_like), song.favorite) { music.like(song) }
            RoundButton(Icons.more, stringResource(R.string.music_more, song.name), onMore, tint = Color.Transparent)
        }
        ScrubBar(music.positionMs, music.durationMs, 0, music::seekTo)
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            Toggle(Icons.shuffle, stringResource(R.string.music_shuffle), music.queue.isShuffled, music::shuffle)
            RoundButton(Icons.previous, stringResource(R.string.music_previous), music::previous, size = 52.dp, tint = Color.Transparent)
            Box(Modifier.size(76.dp), Alignment.Center) {
                if (music.isWaiting && error == null) CircularProgressIndicator(Modifier.size(76.dp), Palette.progress, strokeWidth = 3.dp, trackColor = Color.Transparent)
                RoundButton(if (music.isPlaying) Icons.pause else Icons.play, stringResource(if (music.isPlaying) R.string.pause else R.string.play), music::toggle, Modifier.remembersFocus("play", first = true), size = 68.dp, tint = Palette.raised)
            }
            RoundButton(Icons.next, stringResource(R.string.music_next), music::next, size = 52.dp, tint = Color.Transparent)
            Toggle(if (music.repeat == Repeat.ONE) Icons.repeatOne else Icons.repeat, stringResource(when (music.repeat) { Repeat.OFF -> R.string.music_repeat; Repeat.ALL -> R.string.music_repeat_all; Repeat.ONE -> R.string.music_repeat_one }), music.repeat != Repeat.OFF, music::cycleRepeat)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for ((what, icon, name) in listOf(Triple(Beside.LYRICS, Icons.subtitles, R.string.music_lyrics), Triple(Beside.QUEUE, Icons.list, R.string.music_queue)))
                Chip(stringResource(name), beside == what, { onBeside(if (beside == what) Beside.COVER else what) }, icon = icon)
        }
    }
}

/** A button that stays lit while what it does is on. */
@Composable
private fun Toggle(icon: ImageVector, label: String, isOn: Boolean, onClick: () -> Unit) {
    Box(Modifier.semantics(mergeDescendants = true) { selected = isOn }) {
        RoundButton(icon, label, onClick, tint = Color.Transparent, ink = if (isOn) Palette.progress else Palette.text)
    }
}

@Composable
private fun Lyrics(app: TribuneApp) {
    val music = app.music
    LaunchedEffect(music.song?.id) { music.askLyrics() }
    val lines = music.lyrics ?: return Waiting()
    if (lines.isEmpty()) return Message(stringResource(R.string.music_no_lyrics))
    val here = SongQueue.line(lines, music.positionMs)
    val list = rememberLazyListState()
    // The line being sung stays a little above the middle, unless a finger holds the page.
    LaunchedEffect(here) { if (!list.isScrollInProgress && here >= 0) list.animateScrollToItem(here, -list.layoutInfo.viewportSize.height / 3) }
    LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(vertical = 40.dp)) {
        itemsIndexed(lines) { i, line ->
            Pressable({ music.seekTo(line.atMs) }, Modifier.fillMaxWidth(), grows = false) {
                Text(line.text.ifEmpty { "♪" }, Modifier.padding(horizontal = 8.dp, vertical = 9.dp), if (i == here) Palette.text else Palette.secondary.copy(alpha = 0.6f), style = Type.page.copy(lineHeight = Type.page.fontSize * 1.25f))
            }
        }
    }
}

@Composable
private fun Queue(app: TribuneApp, navigator: Navigator) {
    val music = app.music
    var asking by remember { mutableStateOf<Queued?>(null) }
    val upcoming = music.queue.upcoming
    LazyColumn(Modifier.fillMaxSize()) {
        item("title") { Text(stringResource(if (upcoming.isEmpty()) R.string.music_nothing_next else R.string.music_queue), Modifier.padding(bottom = 8.dp), style = Type.section, textAlign = TextAlign.Start) }
        items(upcoming, key = { it.key }) { queued ->
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Pressable({ music.jump(queued.key) }, Modifier.weight(1f), grows = false, onLongClick = { asking = queued }) {
                    Row(Modifier.fillMaxWidth().padding(6.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                        Cover(queued.song.picture, Modifier.size(42.dp).clip(RoundedCornerShape(6.dp)))
                        Column {
                            Text(queued.song.name, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(queued.song.artist.orEmpty(), color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
                RoundButton(Icons.more, stringResource(R.string.music_more, queued.song.name), { asking = queued }, tint = Color.Transparent)
            }
        }
    }
    asking?.let { SongSheet(app, it.song, navigator, queued = it.key) { asking = null } }
}
