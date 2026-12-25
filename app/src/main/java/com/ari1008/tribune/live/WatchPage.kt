// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.cast.DevicePicker
import com.ari1008.tribune.cast.LiveCastSource
import com.ari1008.tribune.player.GrowingFile
import com.ari1008.tribune.player.WholeScreen
import com.ari1008.tribune.player.rememberSmallWindow
import com.ari1008.tribune.recording.LineQuestion
import com.ari1008.tribune.recording.RecordSheet
import com.ari1008.tribune.recording.RecordingDot
import com.ari1008.tribune.recording.rememberLineRisk
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Form
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.ProgressLine
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import kotlinx.coroutines.delay

/** A channel on the whole screen. Up and Down on the remote go to the next one of the folder it was opened from. */
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun WatchPage(app: TribuneApp, page: Page.Watch, onCast: () -> Unit, onOpen: (Page) -> Unit, onClose: () -> Unit) {
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    if (state.channels.isEmpty()) { if (state.opened && state.source == null) LaunchedEffect(Unit) { onClose() } else Waiting(); return }

    if (page.group.startsWith(COUNTRY_MARK) && state.lineup == null) { LaunchedEffect(Unit) { live.readCountries() }; Waiting(); return }

    val m = LocalMetrics.current
    val tv = m.isTv
    val context = LocalContext.current
    val playback = remember { LivePlayback(context.applicationContext, state.source, app.http, app.line, copies = live::copies, switches = { live.state.value.choices.switches }, recorded = { c -> app.recordings.running(c.id)?.let { r -> GrowingFile.Factory(app.recordings.file(r)) { app.recordings.running(c.id)?.id == r.id } } }) }
    // Fixed when the page opens: a star taken off must not move the channels under the remote.
    val channels = remember { state.inGroup(page.group).ifEmpty { state.channels } }
    var place by remember { mutableIntStateOf(channels.indexOfFirst { it.id == page.channel }.coerceAtLeast(0)) }
    var controls by remember { mutableStateOf(true) }
    var choosing by remember { mutableStateOf(false) }
    var picking by remember { mutableStateOf(false) }
    var uses by remember { mutableIntStateOf(0) }
    var recording by remember { mutableStateOf<Pair<Channel, Programme?>?>(null) }
    val picked = channels[place]
    // Another copy of the station may have taken over.
    val channel = playback.channel?.takeIf { playback.picked?.id == picked.id } ?: picked
    val copies by produceState(emptyList<Channel>(), picked) { value = emptyList(); value = live.copies(picked) }
    var qualities by remember { mutableStateOf(false) }
    val recordings by app.recordings.all.collectAsStateWithLifecycle()
    val own = recordings.firstOrNull { it.isRunning && it.channel.id == channel.id }?.id
    val risk = rememberLineRisk(app, channel.id)
    var played by remember { mutableIntStateOf(-1) }
    LaunchedEffect(place, own, risk?.key) {
        controls = true; uses++
        // Someone going through the channels only opens the one they stop on.
        if (playback.channel != null) { playback.stop(); if (played != place) delay(350) }
        if (risk != null) return@LaunchedEffect
        played = place
        playback.play(picked, channel)
    }
    DisposableEffect(Unit) { onDispose { playback.release() } }
    var left by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { left = true; playback.stop() }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { if (left) { left = false; if (risk == null) playback.retry() } }
    val small = rememberSmallWindow(playback.isPlaying, playback.size)
    WholeScreen(m.form == Form.PHONE, playback.isPlaying)
    fun step(by: Int) { place = (place + by).mod(channels.size) }

    LaunchedEffect(controls, uses, playback.isPlaying, choosing, picking, recording, qualities) { if (controls && playback.isPlaying && !choosing && !picking && !qualities && recording == null) { delay(4000); controls = false } }
    BackHandler(choosing || (tv && controls && playback.isPlaying)) { if (choosing) choosing = false else controls = false }
    if (risk != null) { LineQuestion(app, risk, onClose); return }
    val picture = remember { FocusRequester() }
    val button = remember { FocusRequester() }
    var onPicture by remember { mutableStateOf(false) }
    LaunchedEffect(controls, choosing, playback.failed) { if (tv && !choosing) runCatching { if (controls && uses > 1 && !playback.isWaiting && !playback.failed) button.requestFocus() else picture.requestFocus() } }

    Box(
        Modifier.fillMaxSize().background(Color.Black).onPreviewKeyEvent { event ->
            uses++
            if (event.type != KeyEventType.KeyDown || choosing) return@onPreviewKeyEvent false
            when (event.key) {
                Key.ChannelUp, Key.PageUp, Key.DirectionUp -> { step(-1); true }
                Key.ChannelDown, Key.PageDown, Key.DirectionDown -> { step(1); true }
                else -> false
            }
        }.onKeyEvent { event ->
            if (event.type != KeyEventType.KeyDown || choosing || !onPicture) return@onKeyEvent false
            when (event.key) {
                Key.DirectionCenter, Key.Enter, Key.NumPadEnter, Key.DirectionRight -> { if (playback.failed) playback.retry() else { controls = true; runCatching { button.requestFocus() } }; true }
                Key.DirectionLeft -> { choosing = true; true }
                else -> false
            }
        },
    ) {
        AndroidView({ PlayerView(it).apply { useController = false; player = playback.player; setShutterBackgroundColor(android.graphics.Color.BLACK); isFocusable = false } }, Modifier.fillMaxSize())
        Box(Modifier.fillMaxSize().focusRequester(picture).onFocusChanged { onPicture = it.isFocused }.focusable(tv).pointerInput(Unit) { detectTapGestures { controls = !controls } })
        if (playback.failed) Message(stringResource(R.string.live_failed), Modifier.background(Palette.background.copy(alpha = 0.7f)), stringResource(R.string.retry), playback::retry)
        else if (playback.isWaiting) CircularProgressIndicator(Modifier.align(Alignment.Center).size(56.dp), Palette.progress, trackColor = Color.Transparent)
        val word = playback.switched?.let { stringResource(R.string.live_switched, it.title) } ?: if (playback.isSilent) stringResource(R.string.live_silent) else null
        if (word != null && !small.isOpen) Text(
            word, Modifier.align(Alignment.TopCenter).safeDrawingPadding().padding(top = 24.dp).background(Color(0xCC000000), CircleShape).padding(horizontal = 16.dp, vertical = 8.dp), style = Type.small,
        )
        AnimatedVisibility((controls || playback.failed) && !choosing && !picking && !small.isOpen, enter = fadeIn(), exit = fadeOut()) {
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to Color(0x80000000), 0.3f to Color.Transparent, 0.55f to Color.Transparent, 1f to Color(0xE6000000)))) {
                Box(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = m.margin, vertical = if (tv) 32.dp else 12.dp)) {
                    if (!tv) {
                        RoundButton(Icons.back, stringResource(R.string.back), onClose, tint = Color(0x66000000))
                        if (own == null) RoundButton(Icons.cast, stringResource(R.string.cast_pick), { picking = true }, Modifier.align(Alignment.TopEnd), tint = Color(0x66000000))
                    }
                    val starred = channel.id in state.favorites
                    Column(Modifier.align(Alignment.BottomStart), Arrangement.spacedBy(14.dp)) {
                        Now(live, state, channel, own != null, ChannelName(channel.provided).quality?.label?.takeIf { copies.size > 1 && !channel.title.endsWith(it) })
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            ActionButton(stringResource(R.string.live_channels), { choosing = true }, Modifier.focusRequester(button), Icons.list)
                            ActionButton(stringResource(if (starred) R.string.live_in_mine else R.string.live_add_mine), { live.toggleFavorite(channel) }, icon = if (starred) Icons.star else Icons.starOutline)
                            val on = rememberProgrammes(live, channel, state.guide).firstOrNull { it.isOn(System.currentTimeMillis()) }
                            if (own != null) RoundButton(Icons.stop, stringResource(R.string.recording_stop), { app.recordings.stop(own) })
                            else RoundButton(Icons.record, stringResource(R.string.record), { recording = channel to on })
                            if (on != null && own == null && channel.keeps(on, System.currentTimeMillis())) RoundButton(Icons.replay, stringResource(R.string.live_from_start), { onOpen(Page.Play("${ReplayId(channel.replayId, on.start, on.stop, on.title)}")) })
                            if (copies.size > 1 && own == null) RoundButton(Icons.quality, stringResource(R.string.live_quality), { qualities = true })
                            if (state.allowsMultiview) RoundButton(Icons.tiles, stringResource(R.string.multiview), { onOpen(Page.Multiview(listOf(picked.id))) })
                            if (!tv) {
                                RoundButton(Icons.up, stringResource(R.string.live_previous), { step(-1) })
                                RoundButton(Icons.down, stringResource(R.string.live_following), { step(1) })
                                small.open?.let { RoundButton(Icons.small, stringResource(R.string.small_window), it) }
                            }
                        }
                    }
                }
            }
        }
        if (qualities) SheetFrame(stringResource(R.string.live_quality), picked.title, { qualities = false }) { first ->
            copies.forEachIndexed { i, copy ->
                val isHere = copy.id == channel.id
                SheetLine(copy.copyLabel(), null, if (isHere || i == 0 && copies.none { it.id == channel.id }) Modifier.focusRequester(first) else Modifier, isOn = isHere) { qualities = false; if (!isHere) { playback.stop(); playback.play(picked, copy) } }
            }
        }
        recording?.let { (channel, programme) -> RecordSheet(app, channel, programme, onClose = { recording = null }) }
        if (picking && !small.isOpen) DevicePicker(app, onClose = { picking = false }) { device ->
            // Its stream first: a subscription often allows one.
            playback.stop()
            app.cast.start(LiveCastSource(app, channel, page.group), device)
            onCast()
        }
        if (choosing && !small.isOpen) Channels(live, state, channels, place, onClose = { choosing = false }) { place = it; choosing = false }
    }
}

/** What tells one copy of a station from another: its quality, and its folder. */
private fun Channel.copyLabel(): String = listOfNotNull(ChannelName(provided).quality?.label, group ?: provided).joinToString(" · ")

/** The channel and what is on it, with what follows. */
@Composable
private fun Now(live: LiveTv, state: LiveState, channel: Channel, isRecorded: Boolean, copy: String?) {
    val now by rememberNow()
    val programmes = rememberProgrammes(live, channel, state.guide)
    val on = programmes.firstOrNull { it.isOn(now) }
    val next = programmes.firstOrNull { it.start > now }
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
        Logo(channel, on?.progress(now), 60.dp)
        Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) { LiveBadge(); if (isRecorded) RecordingDot(); Text(listOfNotNull(channel.title, copy).joinToString(" · "), style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis) }
            if (on != null) {
                Text(on.title, style = Type.page, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(hour(on.start), style = Type.small)
                    ProgressLine(on.progress(now), Modifier.weight(1f).clip(CircleShape))
                    Text(hour(on.stop), style = Type.small)
                }
            }
            if (next != null) Text(stringResource(R.string.live_then, hour(next.start), next.title), color = Palette.text.copy(alpha = 0.8f), style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun Channels(live: LiveTv, state: LiveState, channels: List<Channel>, place: Int, onClose: () -> Unit, onPick: (Int) -> Unit) {
    val now by rememberNow()
    val here = remember { FocusRequester() }
    val list = rememberLazyListState((place - 2).coerceAtLeast(0))
    LaunchedEffect(Unit) { runCatching { here.requestFocus() } }
    val tv = LocalMetrics.current.isTv
    Box(Modifier.fillMaxSize().background(Color(0x66000000)).pointerInput(Unit) { detectTapGestures { onClose() } }) {
        LazyColumn(Modifier.width(380.dp).fillMaxHeight().background(Palette.background.copy(alpha = 0.94f)).pointerInput(Unit) { detectTapGestures { } }.safeDrawingPadding().padding(horizontal = 12.dp, vertical = 12.dp), list) {
            itemsIndexed(channels, key = { _, it -> it.id }) { i, channel ->
                val on = rememberProgrammes(live, channel, state.guide).firstOrNull { it.isOn(now) }
                Pressable({ onPick(i) }, Modifier.fillMaxWidth().then(if (i == place) Modifier.focusRequester(here) else Modifier), RoundedCornerShape(12.dp), grows = false, outlined = false) { focused ->
                    val lit = focused && tv
                    Row(Modifier.fillMaxWidth().background(if (lit) Color.White else if (i == place) Palette.raised else Color.Transparent).padding(8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                        Logo(channel, on?.progress(now), 40.dp)
                        Column(Modifier.weight(1f)) {
                            Text(channel.title, color = if (lit) Palette.onWhite else Palette.text, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (on != null) Text(on.title, color = if (lit) Color(0xFF55555B) else Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }
        }
    }
}
