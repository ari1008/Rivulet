// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key as tileKey
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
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
import com.ari1008.tribune.player.GrowingFile
import com.ari1008.tribune.player.WholeScreen
import com.ari1008.tribune.sport.liveChannel
import com.ari1008.tribune.sport.shownName
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.time.LocalDate

/** Whether two channels of the subscription can ever play together. */
val LiveState.allowsMultiview: Boolean get() = source != null && source.connections != 1

/** Up to four live channels, one of them with sound. Each is a whole playback of its own, and recovers from a cut alone. */
@Stable
private class Wall(private val app: TribuneApp, private val context: android.content.Context) {
    class Tile(val id: Int, val playback: LivePlayback)

    val tiles = mutableStateListOf<Tile>()
    var audible by mutableStateOf<Int?>(null); private set
    /** The big one; null shows them all at one size. */
    var main by mutableStateOf<Int?>(null); private set
    private var last = 0

    val channels: List<Channel> get() = tiles.mapNotNull { it.playback.picked }
    val canAdd get() = tiles.size < 4

    /** Whether one more stream goes over what the subscription allows. Recordings on this device count too. */
    fun isOver(channel: Channel): Boolean {
        val allowed = app.live.state.value.source?.connections?.takeIf { it > 0 } ?: return false
        return app.recordings.running(channel.id) == null && channels.count { app.recordings.running(it.id) == null } + app.recordings.all.value.count { it.takesLine } >= allowed
    }

    fun add(channel: Channel) {
        tiles.firstOrNull { it.playback.picked?.id == channel.id }?.let { return listen(it.id) }
        if (!canAdd) return
        val live = app.live
        val playback = LivePlayback(
            context, live.state.value.source, app.http, app.line, isTile = true, switches = { live.state.value.choices.switches },
            // Not a copy that another tile already shows.
            copies = { c -> val shown = tiles.mapNotNullTo(HashSet()) { it.playback.channel?.id }; live.copies(c).filter { it.id == c.id || it.id !in shown } },
            recorded = { c -> app.recordings.running(c.id)?.let { r -> GrowingFile.Factory(app.recordings.file(r)) { app.recordings.running(c.id)?.id == r.id } } },
        )
        val tile = Tile(++last, playback)
        tiles += tile
        if (audible == null) listen(tile.id) else playback.mute(true)
        playback.play(channel)
    }

    fun replace(tile: Tile, channel: Channel) { if (channels.none { it.id == channel.id }) { tile.playback.stop(); tile.playback.play(channel) } }

    fun remove(tile: Tile) {
        tiles -= tile
        tile.playback.release()
        if (main == tile.id || tiles.size < 2) main = null
        if (audible == tile.id) { audible = null; tiles.firstOrNull()?.let { listen(it.id) } }
    }

    fun listen(id: Int) { audible = id; tiles.forEach { it.playback.mute(it.id != id) } }
    fun enlarge(id: Int?) { main = id; if (id != null) listen(id) }
    fun stop() = tiles.forEach { it.playback.stop() }
    fun go() = tiles.forEach { it.playback.retry() }
    fun end() { tiles.forEach { it.playback.release() }; tiles.clear() }
}

/** The channels side by side. A press gives one the sound, two make it big, and a long one shows the rest. */
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun MultiviewPage(app: TribuneApp, first: List<String>, navigator: Navigator) {
    val state by app.live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { app.live.open() }
    if (state.channels.isEmpty()) { if (state.opened && state.source == null) LaunchedEffect(Unit) { navigator.back() } else Waiting(); return }

    val tv = LocalMetrics.current.isTv
    val context = LocalContext.current
    val wall = remember { Wall(app, context.applicationContext) }
    var controls by remember { mutableStateOf(true) }
    var uses by remember { mutableIntStateOf(0) }
    /** Picking a channel, for a tile or for a new one. */
    var picking by remember { mutableStateOf(first.size < 2) }
    var replacing by remember { mutableStateOf<Wall.Tile?>(null) }
    var held by remember { mutableStateOf<Wall.Tile?>(null) }
    var short by remember { mutableStateOf<Channel?>(null) }
    val add = { channel: Channel -> if (wall.isOver(channel)) short = channel else wall.add(channel) }

    LaunchedEffect(Unit) { first.forEach { id -> state.channels.firstOrNull { it.id == id }?.let(wall::add) } }
    DisposableEffect(Unit) { onDispose { wall.end() } }
    // Nobody sees them then, and four streams are a lot to keep pulling.
    var left by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { left = true; wall.stop() }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { if (left) { left = false; wall.go() } }
    WholeScreen(false, wall.tiles.any { it.playback.isPlaying })
    LaunchedEffect(controls, uses, picking, held) { if (controls && !picking && held == null && wall.tiles.size > 1) { delay(5_000); controls = false } }
    LaunchedEffect(wall.tiles.map { it.playback.picked?.id }) { app.live.readCountries() }

    BackHandler(tv && controls && wall.tiles.size > 1) { controls = false }
    val full = { tile: Wall.Tile ->
        val channel = tile.playback.picked
        // Back brings the others again.
        navigator.replace(Page.Multiview(wall.channels.map { it.id }))
        if (channel != null) navigator.open(Page.Watch(channel.id, channel.group ?: EVERY_CHANNEL))
    }
    val firstTile = remember { FocusRequester() }
    LaunchedEffect(wall.tiles.size, picking) { if (tv && !picking) runCatching { firstTile.requestFocus() } }

    Box((if (picking) Modifier.clearAndSetSemantics { } else Modifier).fillMaxSize().background(Color.Black).onPreviewKeyEvent { if (it.key != Key.Back) { controls = true; uses++ }; false }.pointerInput(Unit) { detectTapGestures { controls = !controls; uses++ } }) {
        BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding().padding(if (tv) 20.dp else 6.dp)) {
            val density = LocalDensity.current
            val main = wall.tiles.indexOfFirst { it.id == wall.main }.takeIf { it >= 0 }
            val frames = MultiviewLayout.frames(wall.tiles.size, main, maxWidth.value, maxHeight.value, 8f)
            wall.tiles.forEachIndexed { i, tile ->
                tileKey(tile.id) {
                    val frame = frames[i]
                    val isAudible = tile.id == wall.audible
                    val press = { controls = true; uses++; if (tv && isAudible) held = tile else wall.listen(tile.id) }
                    val hold = { controls = true; uses++; held = tile }
                    val name = tile.playback.picked?.title.orEmpty()
                    val sound = stringResource(if (isAudible) R.string.multiview_sound else R.string.multiview_muted)
                    Box(Modifier.offset(frame.x.dp, frame.y.dp).size(frame.width.dp, frame.height.dp)) {
                        AndroidView({ PlayerView(it).apply { useController = false; player = tile.playback.player; setShutterBackgroundColor(android.graphics.Color.BLACK); isFocusable = false } }, Modifier.fillMaxSize())
                        TileState(tile.playback)
                        if (controls) Caption(app.live, state, tile.playback, isAudible, Modifier.align(Alignment.BottomStart))
                        val border = if (isAudible && controls) Modifier.border(2.dp, Palette.progress, RoundedCornerShape(4.dp)) else Modifier
                        val spoken = Modifier.semantics { contentDescription = "$name, $sound"; selected = isAudible }
                        if (tv && picking) Unit
                        else if (tv) Pressable(press, Modifier.fillMaxSize().then(border).then(spoken).then(if (isAudible || i == 0) Modifier.focusRequester(firstTile) else Modifier), RoundedCornerShape(4.dp), grows = false, outlined = controls, onLongClick = hold) { }
                        else Box(Modifier.fillMaxSize().then(border).then(spoken).pointerInput(tile.id) { detectTapGestures(onDoubleTap = { wall.enlarge(if (wall.main == tile.id) null else tile.id) }, onLongPress = { hold() }) { controls = true; uses++; wall.listen(tile.id) } })
                        if (tile.playback.failed && !tv) ActionButton(stringResource(R.string.retry), tile.playback::retry, Modifier.align(Alignment.BottomCenter).padding(bottom = 10.dp))
                    }
                }
            }
            if (wall.tiles.isEmpty() && !picking) Message(stringResource(R.string.multiview_about), action = stringResource(R.string.multiview_add), onAction = { picking = true })
            // A TV has them in the sheet of each picture: nothing is left between the remote and the channels.
            if (controls && !tv && !picking) Row(Modifier.fillMaxWidth().padding(6.dp), Arrangement.spacedBy(8.dp, Alignment.End)) {
                RoundButton(Icons.close, stringResource(R.string.back), navigator::back, tint = Color(0xAA000000))
                Box(Modifier.weight(1f))
                if (wall.main != null) RoundButton(Icons.tiles, stringResource(R.string.multiview_same), { wall.enlarge(null) }, tint = Color(0xAA000000))
                if (wall.canAdd) RoundButton(Icons.plus, stringResource(R.string.multiview_add), { picking = true }, tint = Color(0xAA000000))
            }
        }
    }
    // Over the pictures, not in their place: without one to draw on, a stream looks frozen and would be started again.
    if (picking) {
        val close = { picking = false; replacing = null; if (wall.tiles.isEmpty()) navigator.back() }
        BackHandler(onBack = close)
        ChannelPicker(app, state, wall.channels.mapTo(HashSet()) { it.id }, close) { channel ->
            replacing?.let { wall.replace(it, channel) } ?: add(channel)
            picking = false; replacing = null; controls = true; uses++
        }
    }
    held?.let { tile ->
        val close = { held = null }
        SheetFrame(tile.playback.picked?.title.orEmpty(), null, close) { start ->
            SheetLine(stringResource(R.string.multiview_full), Icons.whole, Modifier.focusRequester(start)) { close(); full(tile) }
            if (tile.playback.failed) SheetLine(stringResource(R.string.retry), Icons.replay) { close(); tile.playback.retry() }
            if (wall.tiles.size > 1) {
                val isMain = wall.main == tile.id
                SheetLine(stringResource(if (isMain) R.string.multiview_same else R.string.multiview_bigger), Icons.tiles) { close(); wall.enlarge(if (isMain) null else tile.id) }
            }
            if (wall.canAdd) SheetLine(stringResource(R.string.multiview_add), Icons.plus) { close(); picking = true }
            SheetLine(stringResource(R.string.multiview_change), Icons.list) { close(); replacing = tile; picking = true }
            SheetLine(stringResource(R.string.multiview_remove), Icons.close) { close(); wall.remove(tile) }
        }
    }
    short?.let { channel ->
        SheetFrame(stringResource(R.string.multiview_short), stringResource(R.string.multiview_short_about, state.source?.connections ?: 0, channel.title), { short = null }) { start ->
            SheetLine(stringResource(R.string.cancel), Icons.back, Modifier.focusRequester(start)) { short = null }
            SheetLine(stringResource(R.string.multiview_anyway), Icons.plus) { short = null; wall.add(channel) }
        }
    }
}

@Composable
private fun TileState(playback: LivePlayback) {
    if (playback.failed) Column(Modifier.fillMaxSize().background(Palette.surface).padding(10.dp), Arrangement.spacedBy(6.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Icon(Icons.warning, null, Modifier.size(26.dp), Palette.progress)
        Text(stringResource(R.string.live_failed), style = Type.small, textAlign = TextAlign.Center)
        Text(stringResource(R.string.multiview_refused), color = Palette.secondary, style = Type.small, textAlign = TextAlign.Center)
    } else if (playback.isWaiting) Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator(Modifier.size(34.dp), Palette.progress, trackColor = Color.Transparent) }
}

@Composable
private fun Caption(live: LiveTv, state: LiveState, playback: LivePlayback, isAudible: Boolean, modifier: Modifier) {
    val channel = playback.channel ?: return
    val now by rememberNow()
    val on = rememberProgrammes(live, channel, state.guide).firstOrNull { it.isOn(now) }
    val word = playback.switched?.let { stringResource(R.string.live_switched, it.title) } ?: on?.title
    Row(modifier.padding(8.dp).background(Color(0xB3000000), RoundedCornerShape(10.dp)).padding(horizontal = 10.dp, vertical = 5.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Icon(if (isAudible) Icons.volume else Icons.muted, null, Modifier.size(18.dp), Color.White)
        Column {
            Text(channel.title, style = Type.small.copy(fontWeight = Type.label.fontWeight), maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (word != null) Text(word, color = Color.White.copy(alpha = 0.8f), style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** The live matches first, then the person's channels, then all of them. */
@Composable
private fun ChannelPicker(app: TribuneApp, state: LiveState, playing: Set<String>, onClose: () -> Unit, onPick: (Channel) -> Unit) {
    val m = LocalMetrics.current
    var text by remember { mutableStateOf("") }
    val sport by app.sportsHub.state.collectAsStateWithLifecycle()
    val follows by app.sport.follows.collectAsStateWithLifecycle()
    val now by rememberNow()
    LaunchedEffect(Unit) { app.sportsHub.show(LocalDate.now()) }
    val matches = remember(sport, follows, now) { sport.sections(null, follows).flatMap { it.events }.mapNotNull { event -> event.liveChannel(sport.broadcasts[event.id].orEmpty(), now)?.let { event to it } } }
    val asked = plain(text.trim())
    val found by produceState(emptyList<Channel>(), asked, state.channels) {
        if (asked.length < 2) { value = emptyList(); return@produceState }
        delay(200)
        value = withContext(Dispatchers.Default) { val words = asked.split(' '); state.channels.asSequence().filter { c -> plain(c.name).let { name -> words.all(name::contains) } }.take(200).toList() }
    }
    val start = remember { FocusRequester() }
    // The matches come a moment after the channels: the remote follows them up, unless it was used by then.
    /** A field is first in line for a remote, and opens the keyboard: it waits until the list has it. */
    var isReady by remember { mutableStateOf(!m.isTv) }
    var isUsed by remember { mutableStateOf(false) }
    LaunchedEffect(matches.isNotEmpty()) { if (m.isTv && !isUsed) { delay(100); runCatching { start.requestFocus() } }; isReady = true }
    val mine = remember(state.channels, state.favorites) { state.inGroup(MY_CHANNELS) }
    Column(Modifier.fillMaxSize().background(Palette.background).pointerInput(Unit) { detectTapGestures { } }.onPreviewKeyEvent { isUsed = true; false }.safeDrawingPadding().padding(top = 12.dp), Arrangement.spacedBy(8.dp)) {
        Row(Modifier.padding(horizontal = m.margin), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            if (!m.isTv) RoundButton(Icons.back, stringResource(R.string.back), onClose)
            Text(stringResource(R.string.multiview_add), style = Type.page)
        }
        if (!isReady) Box(Modifier.size(56.dp))
        else Field(text, { text = it }, stringResource(R.string.live_find_hint), KeyboardType.Text, modifier = Modifier.padding(horizontal = m.margin).widthIn(max = 620.dp), last = true)
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = m.margin - 8.dp, vertical = 8.dp)) {
            if (asked.length >= 2) {
                if (found.isEmpty()) item { Text(stringResource(R.string.nothing_found, text.trim()), Modifier.padding(8.dp), Palette.secondary) }
                items(found, key = { it.id }) { PickLine(it, null, it.id in playing) { onPick(it) } }
            } else {
                item("live") { Heading(R.string.multiview_matches) }
                if (matches.isEmpty()) item("none") { Text(stringResource(if (sport.isLoading) R.string.sport_searching else R.string.multiview_no_match), Modifier.padding(8.dp), Palette.secondary) }
                itemsIndexed(matches, key = { _, it -> "m:${it.first.id}" }) { i, (event, channel) -> PickLine(channel, event.shownName(), channel.id in playing, if (i == 0) Modifier.focusRequester(start) else Modifier) { onPick(channel) } }
                if (mine.isNotEmpty()) {
                    item("mine") { Heading(R.string.live_mine) }
                    itemsIndexed(mine, key = { _, it -> "s:${it.id}" }) { i, it -> PickLine(it, null, it.id in playing, if (matches.isEmpty() && i == 0) Modifier.focusRequester(start) else Modifier) { onPick(it) } }
                }
                item("every") { Heading(R.string.live_every) }
                itemsIndexed(state.channels, key = { _, it -> it.id }) { i, it -> PickLine(it, null, it.id in playing, if (matches.isEmpty() && mine.isEmpty() && i == 0) Modifier.focusRequester(start) else Modifier) { onPick(it) } }
            }
        }
    }
}

@Composable
private fun Heading(text: Int) = Text(stringResource(text), Modifier.padding(horizontal = 8.dp).padding(top = 14.dp, bottom = 6.dp), style = Type.section)

@Composable
private fun PickLine(channel: Channel, match: String?, isOn: Boolean, spot: Modifier = Modifier, onClick: () -> Unit) {
    Pressable(onClick, spot.fillMaxWidth(), RoundedCornerShape(12.dp), grows = false, outlined = false) { focused ->
        val lit = focused && LocalMetrics.current.isTv
        val ink = if (lit) Palette.onWhite else Palette.text
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Color.Transparent).padding(8.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Logo(channel, null, 40.dp)
            Column(Modifier.weight(1f)) {
                Text(match ?: channel.title, color = ink, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (match != null) Text(channel.title, color = if (lit) Color(0xFF55555B) else Palette.secondary, style = Type.small, maxLines = 1)
            }
            if (isOn) Icon(Icons.check, null, Modifier.size(20.dp), ink)
        }
    }
}
