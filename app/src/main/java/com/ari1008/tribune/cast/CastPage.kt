// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.playable
import com.ari1008.tribune.live.Logo
import com.ari1008.tribune.live.inGroup
import com.ari1008.tribune.player.Choice
import com.ari1008.tribune.player.ScrubBar
import com.ari1008.tribune.player.name
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.explain
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

private const val SKIP_MS = 10_000L

/** A panel from the side, closed by a touch beside it. */
@Composable
private fun SidePanel(title: String, onClose: () -> Unit, content: @Composable () -> Unit) {
    BackHandler { onClose() }
    Box(Modifier.fillMaxSize().background(Color(0x66000000)).pointerInput(Unit) { detectTapGestures { onClose() } }, Alignment.CenterEnd) {
        Column(Modifier.widthIn(max = 380.dp).fillMaxHeight().background(Palette.surface).pointerInput(Unit) { detectTapGestures { } }.safeDrawingPadding().padding(horizontal = 16.dp)) {
            Text(title, Modifier.padding(start = 8.dp, top = 20.dp, bottom = 8.dp), style = Type.section)
            content()
        }
    }
}

/** The TVs of this Wi-Fi. They are looked for only while this is open. */
@Composable
fun DevicePicker(app: TribuneApp, onClose: () -> Unit, onPick: (CastDevice) -> Unit) {
    val devices by app.castDevices.devices.collectAsStateWithLifecycle()
    DisposableEffect(Unit) { app.castDevices.start(); onDispose { app.castDevices.stop() } }
    var isLong by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { delay(8_000); isLong = true }
    SidePanel(stringResource(R.string.cast_pick), onClose) {
        LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            items(devices, { it.id }) { device -> Choice(device.name, device.id == app.cast.device?.id) { onPick(device) } }
            if (devices.isEmpty()) item {
                Row(Modifier.padding(12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                    CircularProgressIndicator(Modifier.size(22.dp), Palette.progress, strokeWidth = 2.dp)
                    Text(stringResource(R.string.cast_searching), color = Palette.secondary)
                }
            }
            if (devices.isEmpty() && isLong) item { Text(stringResource(R.string.cast_none), Modifier.padding(12.dp), Palette.secondary, style = Type.small) }
        }
    }
}

/** A title or a channel opened while a TV is in use goes to that TV. */
@Composable
fun CastAway(app: TribuneApp, server: MediaServer, page: Page, onDone: () -> Unit, onClose: () -> Unit) {
    var error by remember { mutableStateOf<Throwable?>(null) }
    var tries by remember { mutableIntStateOf(0) }
    LaunchedEffect(tries) {
        error = null
        try {
            if (page is Page.Play) {
                val title = server.playable(page.id)
                app.cast.play(EmbyCastSource(app, server.of(title.id), title, page.version?.ifEmpty { null }, page.atMs ?: title.positionMs))
            } else if (page is Page.Watch) {
                val channel = app.live.state.value.channels.firstOrNull { it.id == page.channel } ?: return@LaunchedEffect onClose()
                app.cast.play(LiveCastSource(app, channel, page.group))
            }
            onDone()
        } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
    }
    val failed = error
    Box(Modifier.fillMaxSize()) {
        if (failed == null) Waiting() else {
            Message(explain(failed), action = stringResource(R.string.retry)) { tries++ }
            RoundButton(Icons.back, stringResource(R.string.back), onClose, Modifier.safeDrawingPadding().padding(16.dp))
        }
    }
}

/** What plays on the TV, under the pages. Opens the remote control. */
@Composable
fun CastBar(app: TribuneApp, modifier: Modifier = Modifier, onOpen: () -> Unit) {
    val cast = app.cast
    val device = cast.device ?: return
    val item = cast.item ?: return
    Row(modifier.fillMaxWidth().background(Palette.raised), verticalAlignment = Alignment.CenterVertically) {
        Pressable(onOpen, Modifier.weight(1f), RoundedCornerShape(0.dp), grows = false) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                Icon(Icons.cast, null, Modifier.size(22.dp), Palette.text)
                Column {
                    Text(item.title, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(stringResource(R.string.cast_on, device.name), color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        RoundButton(if (cast.isPlaying) Icons.pause else Icons.play, stringResource(if (cast.isPlaying) R.string.pause else R.string.play), cast::toggle, Modifier.padding(end = 8.dp), tint = Color.Transparent)
    }
}

/** The remote control of the TV: the player's own controls, without a picture. */
@Composable
fun CastPage(app: TribuneApp, onClose: () -> Unit, onHere: (Page) -> Unit) {
    val cast = app.cast
    val device = cast.device
    val item = cast.item
    if (device == null || item == null) { LaunchedEffect(Unit) { onClose() }; return }
    var choosing by remember { mutableStateOf(false) }
    val error = cast.error

    @Composable
    fun Controls(modifier: Modifier) {
        Column(modifier, Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(item.title, style = Type.page, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                if (item.subtitle != null) Text(item.subtitle, color = Palette.secondary, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
            }
            if (error != null) {
                Text(explain(error), color = Palette.secondary, textAlign = TextAlign.Center)
                ActionButton(stringResource(R.string.retry), cast::retry, icon = Icons.replay, main = true)
            } else {
                if (!item.isLive) ScrubBar(cast.positionMs, cast.durationMs, 0, cast::seekTo)
                Row(horizontalArrangement = Arrangement.spacedBy(18.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (item.isLive) Zap(app, -1) else RoundButton(Icons.rewind, stringResource(R.string.back_seconds, 10), { cast.skip(-SKIP_MS) }, size = 52.dp)
                    Box(Modifier.size(76.dp), Alignment.Center) {
                        if (cast.isBusy) CircularProgressIndicator(Modifier.size(76.dp), Palette.progress, strokeWidth = 3.dp, trackColor = Color.Transparent)
                        RoundButton(if (cast.isPlaying) Icons.pause else Icons.play, stringResource(if (cast.isPlaying) R.string.pause else R.string.play), cast::toggle, size = 68.dp, tint = Palette.raised)
                    }
                    if (item.isLive) Zap(app, 1) else RoundButton(Icons.forward, stringResource(R.string.forward_seconds, 10), { cast.skip(SKIP_MS) }, size = 52.dp)
                }
            }
            cast.volume?.takeIf { it.canChange }?.let { Volume(cast, it) }
            val source = cast.source
            if (source != null && (source.audioTracks.size > 1 || source.subtitles.isNotEmpty())) ActionButton(stringResource(R.string.audio_subtitles), { choosing = true }, Modifier.fillMaxWidth(), Icons.subtitles)
            if (cast.next != null) ActionButton(stringResource(R.string.next_episode), cast::playNext, Modifier.fillMaxWidth(), Icons.next)
            ActionButton(stringResource(R.string.cast_here), {
                val page = when (source) {
                    is EmbyCastSource -> Page.Play(source.title.id, source.versionId, cast.positionMs)
                    is LiveCastSource -> Page.Watch(source.channel.id, source.group)
                    else -> null
                }
                cast.stop()
                page?.let(onHere)
            }, Modifier.fillMaxWidth(), Icons.small)
            ActionButton(stringResource(R.string.cast_stop), cast::stop, Modifier.fillMaxWidth(), Icons.stop)
        }
    }

    Box(Modifier.fillMaxSize()) {
        BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = LocalMetrics.current.margin)) {
            @Composable
            fun Picture(height: Dp) {
                val channel = (cast.source as? LiveCastSource)?.channel
                if (channel != null) Logo(channel, null, height * 0.5f)
                else Artwork(item.artwork?.let { Picture(it) }, 300.dp, item.title, Modifier.size(height * 0.67f, height).clip(RoundedCornerShape(14.dp)))
            }
            if (maxWidth > maxHeight) Row(Modifier.fillMaxSize().padding(top = 56.dp, bottom = 12.dp), Arrangement.spacedBy(32.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
                val height = (this@BoxWithConstraints.maxHeight - 90.dp).coerceAtMost(420.dp)
                Picture(height)
                LazyColumn(Modifier.widthIn(max = 460.dp).fillMaxHeight(), verticalArrangement = Arrangement.Center) { item { Controls(Modifier.fillMaxWidth()) } }
            } else Column(Modifier.fillMaxSize().padding(top = 60.dp, bottom = 16.dp), Arrangement.Center, Alignment.CenterHorizontally) {
                // The controls come first: the picture takes what they leave.
                Box(Modifier.weight(1f, fill = false).padding(bottom = 18.dp), Alignment.Center) {
                    val height = (this@BoxWithConstraints.maxHeight * 0.42f)
                    Picture(height)
                }
                Controls(Modifier.widthIn(max = 460.dp).fillMaxWidth())
            }
        }
        Row(Modifier.fillMaxWidth().safeDrawingPadding().padding(12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            RoundButton(Icons.down, stringResource(R.string.back), onClose)
            Icon(Icons.cast, null, Modifier.size(20.dp), Palette.secondary)
            Text(stringResource(if (cast.phase == CastController.Phase.CONNECTING && error == null) R.string.cast_connecting else R.string.cast_on, device.name), color = Palette.secondary, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (choosing) Tracks(cast) { choosing = false }
    }
}

/** The channel before or after, in the folder it was opened from. */
@Composable
private fun Zap(app: TribuneApp, by: Int) {
    val source = app.cast.source as? LiveCastSource ?: return
    RoundButton(if (by < 0) Icons.up else Icons.down, stringResource(if (by < 0) R.string.live_previous else R.string.live_following), {
        val state = app.live.state.value
        val channels = state.inGroup(source.group).ifEmpty { state.channels }
        val place = channels.indexOfFirst { it.id == source.channel.id }
        if (channels.isNotEmpty()) app.cast.play(LiveCastSource(app, channels[(place + by).mod(channels.size)], source.group))
    }, size = 52.dp)
}

@Composable
private fun Volume(cast: CastController, volume: CastVolume) {
    val label = stringResource(R.string.volume)
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
        RoundButton(if (volume.isMuted) Icons.muted else Icons.volume, stringResource(if (volume.isMuted) R.string.unmute else R.string.mute), { cast.mute(!volume.isMuted) }, tint = Color.Transparent)
        Slider(
            if (volume.isMuted) 0f else volume.level, cast::changeVolume, Modifier.weight(1f).semantics { contentDescription = label },
            colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White, inactiveTrackColor = Palette.track),
        )
    }
}

@Composable
private fun Tracks(cast: CastController, onClose: () -> Unit) {
    val source = cast.source ?: return
    SidePanel(stringResource(R.string.audio), onClose) {
        LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            items(source.audioTracks, { "a${it.index}" }) { track -> Choice(name(track), track.index == source.audioIndex) { cast.chooseAudio(track.index); onClose() } }
            item { Text(stringResource(R.string.subtitles), Modifier.padding(start = 8.dp, top = 20.dp, bottom = 8.dp), style = Type.section) }
            item { Choice(stringResource(R.string.subtitles_off), source.subtitleIndex == null) { cast.chooseSubtitle(null); onClose() } }
            items(source.subtitles, { "s${it.index}" }) { track -> Choice(name(track), track.index == source.subtitleIndex) { cast.chooseSubtitle(track.index); onClose() } }
        }
    }
}
