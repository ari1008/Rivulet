// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.app.Activity
import android.content.pm.ActivityInfo
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import androidx.media3.ui.SubtitleView
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.episodeCode
import com.ari1008.tribune.ui.episodeName
import com.ari1008.tribune.ui.explain
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull

private const val STEP_MS = 10_000L

@OptIn(UnstableApi::class)
@Composable
fun PlayerPage(app: TribuneApp, server: EmbyServer, page: Page.Play, onClose: () -> Unit, onOther: (Page.Play) -> Unit) {
    val context = LocalContext.current
    val tv = LocalMetrics.current.isTv
    val owner = app.downloads.owner(server, page.id)
    // A version picked by hand is asked of the server, unless it is the one kept here.
    val kept = remember { app.downloads.ready(owner, page.id)?.takeIf { page.version.isNullOrEmpty() || page.version == it.sourceId } }
    val playback = remember { if (kept != null) DownloadPlayback(context.applicationContext, app, kept.owner) else if (page.id.startsWith(PanelId.SOURCE)) PanelPlayback(context.applicationContext, app, app.films) else EmbyPlayback(context.applicationContext, app, server) }
    var opened by remember { mutableStateOf(false) }
    var openError by remember { mutableStateOf<Throwable?>(null) }
    var tries by remember { mutableIntStateOf(0) }
    LaunchedEffect(tries) {
        // Asked again rather than taken from the page: another device may have moved the resume point.
        runCatching {
            if (kept == null) app.source(server, page.id).detail(page.id).title
            // With no network, or a server that is slow to say so, what is known here is enough.
            else app.downloads.title(kept, withTimeoutOrNull(2_500) { runCatching { app.source(server, page.id).detail(page.id).title }.getOrNull() })
        }
            .onSuccess { title -> opened = true; openError = null; playback.open(title, page.version, page.fromStart) }
            .onFailure { openError = it }
    }
    DisposableEffect(Unit) { onDispose { playback.release() } }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { playback.leave() }
    LaunchedEffect(playback.handOver) { playback.handOver?.let { onOther(Page.Play(it.id, fromStart = true)) } }
    LaunchedEffect(playback.finished) { if (playback.finished) onClose() }
    WholeScreen(!tv && !LocalMetrics.current.form.let { it == com.ari1008.tribune.ui.Form.TABLET }, playback.isPlaying)

    val small = rememberSmallWindow(playback.isPlaying, playback.size)

    var controls by remember { mutableStateOf(true) }
    var choosing by remember { mutableStateOf(false) }
    // Counts touches and key presses, so that the controls stay while they are used.
    var uses by remember { mutableIntStateOf(0) }
    LaunchedEffect(controls, uses, playback.isPlaying, choosing) {
        if (controls && playback.isPlaying && !choosing) { delay(4000); controls = false }
    }
    BackHandler(choosing || (tv && controls && playback.isPlaying)) { if (choosing) choosing = false else controls = false }

    val picture = remember { FocusRequester() }
    val playButton = remember { FocusRequester() }
    LaunchedEffect(controls, choosing) { if (tv && !choosing) runCatching { if (controls) playButton.requestFocus() else picture.requestFocus() } }

    Box(
        Modifier.fillMaxSize().background(Color.Black).onPreviewKeyEvent { uses++; false }
            .onKeyEvent { event ->
                if (controls || choosing || event.type != KeyEventType.KeyDown) return@onKeyEvent false
                when (event.key) {
                    Key.DirectionCenter, Key.Enter, Key.NumPadEnter -> { if (playback.skip != null) skip(playback) else { playback.toggle(); controls = true }; true }
                    Key.DirectionLeft -> { playback.seekTo(playback.positionMs - STEP_MS); controls = true; true }
                    Key.DirectionRight -> { playback.seekTo(playback.positionMs + STEP_MS); controls = true; true }
                    Key.DirectionUp, Key.DirectionDown -> { controls = true; true }
                    else -> false
                }
            },
    ) {
        AndroidView({ PlayerView(it).apply { useController = false; player = playback.player; setShutterBackgroundColor(android.graphics.Color.BLACK); isFocusable = false } }, Modifier.fillMaxSize())
        if (playback.beside.chosen != null) {
            // Above the controls while they show.
            val lift by animateFloatAsState(if (controls && !small.isOpen) 0.24f else 0.08f, label = "lift")
            AndroidView({ SubtitleView(it).apply { setUserDefaultStyle(); setUserDefaultTextSize() } }, Modifier.fillMaxSize()) { it.setBottomPaddingFraction(lift); it.setCues(playback.beside.cues) }
        }
        Box(
            Modifier.fillMaxSize().focusRequester(picture).focusable(tv).pointerInput(Unit) {
                detectTapGestures(
                    onTap = { controls = !controls },
                    onDoubleTap = { at -> playback.seekTo(playback.positionMs + if (at.x < size.width / 2) -STEP_MS else STEP_MS) },
                )
            },
        )
        val error = openError ?: playback.error
        if (error != null) {
            Message(explain(error), Modifier.background(Palette.background.copy(alpha = 0.8f)), stringResource(R.string.retry)) { if (opened) playback.retry() else tries++ }
            if (!tv) RoundButton(Icons.back, stringResource(R.string.back), onClose, Modifier.safeDrawingPadding().padding(16.dp))
            return@Box
        }
        if (playback.isWaiting) CircularProgressIndicator(Modifier.align(Alignment.Center).size(56.dp), Palette.progress, trackColor = Color.Transparent)
        if (playback.isSilent) Text(
            stringResource(R.string.title_silent), Modifier.align(Alignment.TopCenter).safeDrawingPadding().padding(top = 24.dp).background(Color(0xCC000000), CircleShape).padding(horizontal = 16.dp, vertical = 8.dp), style = Type.small,
        )
        AnimatedVisibility(controls && !choosing && !small.isOpen, enter = fadeIn(), exit = fadeOut()) {
            Controls(playback, playButton, onClose, onTracks = { choosing = true }, small.open)
        }
        if (playback.skip != null && !controls && !small.isOpen) SkipButton(playback, Modifier.align(Alignment.BottomEnd).safeDrawingPadding().padding(32.dp))
        if (choosing && !small.isOpen) TrackPanel(playback) { choosing = false }
    }
}

private fun skip(playback: TitlePlayback) {
    val range = playback.skip ?: return
    if (range.isCredits && playback.next != null) playback.playNext() else playback.seekTo(range.endMs)
}

@Composable
private fun SkipButton(playback: TitlePlayback, modifier: Modifier = Modifier) {
    val range = playback.skip ?: return
    if (range.isCredits && playback.next == null) return
    ActionButton(stringResource(if (range.isCredits) R.string.next_episode else R.string.skip_intro), { skip(playback) }, modifier, Icons.next, main = true)
}

@Composable
private fun Controls(playback: TitlePlayback, playButton: FocusRequester, onClose: () -> Unit, onTracks: () -> Unit, onSmall: (() -> Unit)?) {
    val m = LocalMetrics.current
    val title = playback.title
    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to Color(0x99000000), 0.3f to Color(0x33000000), 0.6f to Color(0x33000000), 1f to Color(0xE6000000)))) {
        Box(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = m.margin, vertical = if (m.isTv) 32.dp else 12.dp)) {
            if (!m.isTv) RoundButton(Icons.back, stringResource(R.string.back), onClose, tint = Color(0x66000000))
            val toggle = stringResource(if (playback.isPlaying) R.string.pause else R.string.play)
            val toggleIcon = if (playback.isPlaying) Icons.pause else Icons.play
            if (!m.isTv && !playback.isWaiting) RoundButton(toggleIcon, toggle, playback::toggle, Modifier.align(Alignment.Center), 72.dp, Color(0x66000000))
            Column(Modifier.align(Alignment.BottomStart), Arrangement.spacedBy(12.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(title?.headline.orEmpty(), style = Type.page, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (title?.kind == Kind.EPISODE) Text(listOfNotNull(episodeCode(title), episodeName(title)).joinToString(" · "), color = Palette.text.copy(alpha = 0.8f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    SkipButton(playback)
                }
                if (m.isTv) { ScrubBar(playback); Buttons(playback, onTracks, Modifier.focusRequester(playButton), toggleIcon, toggle, null) }
                else { ScrubBar(playback); Buttons(playback, onTracks, null, toggleIcon, toggle, onSmall) }
            }
        }
    }
}

@Composable
private fun Buttons(playback: TitlePlayback, onTracks: () -> Unit, tvPlay: Modifier?, icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, onSmall: (() -> Unit)?) {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (tvPlay != null) ActionButton(label, playback::toggle, tvPlay, icon)
        ActionButton(stringResource(R.string.audio_subtitles), onTracks, icon = Icons.subtitles)
        if (playback.next != null) ActionButton(stringResource(R.string.next_episode), playback::playNext, icon = Icons.next)
        if (onSmall != null) RoundButton(Icons.small, stringResource(R.string.small_window), onSmall)
    }
}

/** Where the film is, dragged with a finger or moved with the remote's left and right. */
@Composable
private fun ScrubBar(playback: TitlePlayback) {
    val duration = playback.durationMs.coerceAtLeast(1)
    var dragged by remember { mutableStateOf<Float?>(null) }
    var focused by remember { mutableStateOf(false) }
    // A held key goes faster and faster.
    var streak by remember { mutableIntStateOf(0) }
    val shown = dragged ?: (playback.positionMs.toFloat() / duration).coerceIn(0f, 1f)
    val label = stringResource(R.string.position)
    val tv = LocalMetrics.current.isTv
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(clock((shown * duration).toLong()), style = Type.label)
        BoxWithConstraints(
            Modifier.weight(1f).height(36.dp)
                .semantics { contentDescription = label; progressBarRangeInfo = ProgressBarRangeInfo(shown, 0f..1f); setProgress { playback.seekTo((it * duration).toLong()); true } }
                .onFocusChanged { focused = it.isFocused }
                .onKeyEvent { event ->
                    val way = when (event.key) { Key.DirectionLeft -> -1; Key.DirectionRight -> 1; else -> return@onKeyEvent false }
                    if (event.type == KeyEventType.KeyUp) streak = 0 else { streak++; playback.seekTo(playback.positionMs + way * STEP_MS * (1 + streak / 8)) }
                    true
                }
                .focusable(tv)
                .pointerInput(duration) { detectTapGestures { playback.seekTo((it.x / size.width * duration).toLong()) } }
                .pointerInput(duration) {
                    var x = 0f
                    detectHorizontalDragGestures(
                        onDragStart = { x = it.x; dragged = (x / size.width).coerceIn(0f, 1f) },
                        onDragEnd = { dragged?.let { playback.seekTo((it * duration).toLong()) }; dragged = null },
                        onDragCancel = { dragged = null },
                    ) { _, by -> x += by; dragged = (x / size.width).coerceIn(0f, 1f) }
                },
            Alignment.CenterStart,
        ) {
            val thick = if (focused || dragged != null) 8.dp else 5.dp
            Box(Modifier.fillMaxWidth().height(thick).background(Color(0x59FFFFFF), CircleShape))
            Box(Modifier.fillMaxWidth((playback.bufferedMs.toFloat() / duration).coerceIn(0f, 1f)).height(thick).background(Color(0x59FFFFFF), CircleShape))
            Box(Modifier.fillMaxWidth(shown).height(thick).background(Palette.progress, CircleShape))
            if (!tv || focused) Box(Modifier.offset(x = (maxWidth - 16.dp) * shown).size(16.dp).background(Color.White, CircleShape))
        }
        Text(clock(duration), style = Type.label)
    }
}

internal fun clock(ms: Long): String {
    val s = ms / 1000
    return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60)
}

@Composable
private fun TrackPanel(playback: TitlePlayback, onClose: () -> Unit) {
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
    Box(Modifier.fillMaxSize().background(Color(0x99000000)).pointerInput(Unit) { detectTapGestures { onClose() } }, Alignment.CenterEnd) {
        LazyColumn(Modifier.width(340.dp).fillMaxHeight().background(Palette.surface).pointerInput(Unit) { detectTapGestures { } }.safeDrawingPadding().padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            item { Text(stringResource(R.string.audio), Modifier.padding(8.dp), style = Type.section) }
            items(playback.audioTracks.size) { i ->
                val track = playback.audioTracks[i]
                Choice(name(track), track.index == playback.audioIndex, if (i == 0) Modifier.focusRequester(first) else Modifier) { playback.chooseAudio(track.index) }
            }
            item { Text(stringResource(R.string.subtitles), Modifier.padding(start = 8.dp, top = 20.dp, bottom = 8.dp), style = Type.section) }
            item { Choice(stringResource(R.string.subtitles_off), playback.subtitleIndex == null && playback.beside.chosen == null, if (playback.audioTracks.isEmpty()) Modifier.focusRequester(first) else Modifier) { playback.pickSubtitle(null) } }
            items(playback.subtitles.size) { i ->
                val track = playback.subtitles[i]
                Choice(name(track), track.index == playback.subtitleIndex) { playback.pickSubtitle(track.index) }
            }
        }
    }
}

@Composable
private fun name(track: Track) = track.name ?: stringResource(R.string.track_unknown, track.index + 1)

@Composable
private fun Choice(text: String, selected: Boolean, modifier: Modifier = Modifier, onPick: () -> Unit) {
    Pressable(onPick, modifier.fillMaxWidth(), grows = false) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 12.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Box(Modifier.size(20.dp)) { if (selected) Icon(Icons.check, null, tint = Palette.text) }
            Text(text, maxLines = 2, overflow = TextOverflow.Ellipsis, style = if (selected) Type.label else Type.body)
        }
    }
}

/** No bars, no sleep while it plays, and a phone turned on its side. */
@Composable
internal fun WholeScreen(turns: Boolean, awake: Boolean) {
    val activity: Activity = LocalActivity.current ?: return
    DisposableEffect(activity) {
        val bars = WindowCompat.getInsetsController(activity.window, activity.window.decorView)
        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        bars.hide(WindowInsetsCompat.Type.systemBars())
        val before = activity.requestedOrientation
        if (turns) activity.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        onDispose {
            bars.show(WindowInsetsCompat.Type.systemBars())
            activity.requestedOrientation = before
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }
    DisposableEffect(awake) {
        if (awake) activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { }
    }
}
