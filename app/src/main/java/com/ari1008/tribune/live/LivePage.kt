// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.compose.SubcomposeAsyncImage
import coil3.request.ImageRequest
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.locks.LockedFolders
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.Form
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalFocusMemory
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.ProgressLine
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.shadeBottom
import com.ari1008.tribune.ui.underBar
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Date

/** What a page of channels shows: a folder of the subscription, or one of these. */
const val EVERY_CHANNEL = ""
const val MY_CHANNELS = "\u2605"
/** Before the id of a list the person made, and before the code of a country. */
const val LIST_MARK = "\u2605l:"
const val COUNTRY_MARK = "\u2605c:"

fun LiveState.inGroup(group: String): List<Channel> = when (group) {
    EVERY_CHANNEL -> channels
    MY_CHANNELS -> channels.filter { it.id in favorites }
    else -> when {
        group.startsWith(LIST_MARK) -> {
            val wanted = choices.lists.firstOrNull { it.id == group.removePrefix(LIST_MARK) }?.channels.orEmpty()
            val ids = wanted.toHashSet()
            val found = channels.filter { it.id in ids }.associateBy { it.id }
            wanted.mapNotNull(found::get)
        }
        group.startsWith(COUNTRY_MARK) -> lineup?.channels(group.removePrefix(COUNTRY_MARK)).orEmpty()
        else -> channels.filter { it.group == group }
    }
}

/** Whether [group] still exists. A country is not known to be gone before they were read. */
fun LiveState.has(group: String): Boolean = when {
    group == EVERY_CHANNEL -> true
    group == MY_CHANNELS -> favorites.isNotEmpty()
    group.startsWith(LIST_MARK) -> choices.lists.any { LIST_MARK + it.id == group }
    group.startsWith(COUNTRY_MARK) -> lineup == null || lineup.countries.any { COUNTRY_MARK + it.key == group }
    else -> group in groups
}

@Composable
private fun Country.label(): String {
    val name = name(LocalConfiguration.current.locales[0]) ?: return stringResource(R.string.live_no_country)
    return "$flag $name"
}

/** The time, moving twice a minute. */
@Composable
fun rememberNow(): State<Long> = produceState(System.currentTimeMillis()) { while (true) { delay(30_000); value = System.currentTimeMillis() } }

@Composable
fun rememberProgrammes(live: LiveTv, channel: Channel?, guide: Int): List<Programme> {
    val programmes by produceState(channel?.let(live::known).orEmpty(), channel, guide) { value = if (channel == null) emptyList() else live.programmes(channel) }
    return programmes
}

@Composable
fun hour(time: Long): String {
    val context = LocalContext.current
    // As the device writes it, 24 hours or not.
    return android.text.format.DateFormat.getTimeFormat(context).format(Date(time))
}

fun dayName(time: Long): String = android.text.format.DateFormat.format("EEEE", Date(time)).toString().replaceFirstChar { it.uppercase() }

@Composable
fun LivePage(app: TribuneApp, navigator: Navigator) {
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    when {
        !state.opened -> Waiting()
        // With its own memory, so that the remote lands on the first channel once they are read.
        state.source == null -> CompositionLocalProvider(LocalFocusMemory provides remember { mutableStateOf(null) }) { AddSource(live) }
        state.channels.isEmpty() && state.error != null -> Message(explain(state.error!!), action = stringResource(R.string.retry), onAction = live::refresh)
        state.channels.isEmpty() -> Waiting()
        else -> LiveContent(app, live, state, navigator)
    }
}

@Composable
private fun LiveContent(app: TribuneApp, live: LiveTv, state: LiveState, navigator: Navigator) {
    val m = LocalMetrics.current
    var group by rememberSaveable { mutableStateOf(if (state.favorites.isEmpty()) EVERY_CHANNEL else MY_CHANNELS) }
    var asGuide by rememberSaveable { mutableStateOf(false) }
    var choosing by rememberSaveable { mutableStateOf(false) }
    // A favourite taken off must not leave an empty page, nor a folder the list no longer has.
    val shown = if (state.has(group)) group else EVERY_CHANNEL
    val channels = remember(state.channels, shown, if (shown == MY_CHANNELS) state.favorites else null, state.choices.lists, state.lineup) { state.inGroup(shown) }
    LaunchedEffect(state.channels) { live.readCountries() }
    LaunchedEffect(channels) { delay(1_500); live.looksAt(channels) }
    var held by remember { mutableStateOf<Channel?>(null) }
    var heldScope by remember { mutableStateOf<String?>(null) }
    val locked by app.folderLock.state.collectAsStateWithLifecycle()
    held?.let { c -> ChannelSheet(app, navigator, state.channels.firstOrNull { it.id == c.id } ?: c, shown, channels) { held = null } }
    heldScope?.let { ScopeSheet(app, navigator, it) { heldScope = null } }

    if (choosing) {
        BackHandler { choosing = false }
        Folders(app, state, navigator, locked, onHold = { heldScope = it }, onHoldChannel = { held = it }, onPick = { group = it; choosing = false })
        return
    }
    Column(Modifier.fillMaxSize().underBar()) {
        if (!m.isTv) Row(Modifier.fillMaxWidth().padding(horizontal = m.margin).padding(bottom = 10.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Text(stringResource(R.string.tab_live), Modifier.weight(1f), style = Type.page)
            if (m.isPhone) RoundButton(Icons.trophy, stringResource(R.string.sport), { navigator.open(Page.Sport) })
            else if (state.allowsMultiview) RoundButton(Icons.tiles, stringResource(R.string.multiview), { navigator.open(Page.Multiview()) })
            RoundButton(Icons.search, stringResource(R.string.live_find), { choosing = true })
            RoundButton(Icons.record, stringResource(R.string.recordings), { navigator.open(Page.Recordings) })
            RoundButton(if (asGuide) Icons.list else Icons.calendar, stringResource(if (asGuide) R.string.live_as_list else R.string.live_guide), { asGuide = !asGuide })
        }
        // A new list or a folder kept at the front comes before what is in sight: back to the start to show it.
        key(state.choices.lists.size, state.choices.pins.size) {
            Shelf(gap = 8.dp, vertical = 0.dp) {
                if (m.isTv) {
                    item("guide") { Chip(stringResource(if (asGuide) R.string.live_as_list else R.string.live_guide), false, { asGuide = !asGuide }) }
                    item("recordings") { Chip(stringResource(R.string.recordings), false, { navigator.open(Page.Recordings) }, Modifier.remembersFocus("recordings"), Icons.record) }
                    if (state.allowsMultiview) item("multiview") { Chip(stringResource(R.string.multiview), false, { navigator.open(Page.Multiview()) }, Modifier.remembersFocus("multiview"), Icons.tiles) }
                    item("find") { Chip(stringResource(R.string.live_find), false, { choosing = true }) }
                }
                if (state.favorites.isNotEmpty()) item("mine") { Chip(stringResource(R.string.live_mine), shown == MY_CHANNELS, { group = MY_CHANNELS }) }
                items(state.choices.lists, key = { "l:${it.id}" }) { list -> val scope = LIST_MARK + list.id; Chip(list.name, shown == scope, { group = scope }, onLong = { heldScope = scope }) }
                val pinned = state.choices.pins.filter { it in state.groups }
                items(pinned, key = { "p:$it" }) { Chip(it, shown == it, { group = it }, icon = Icons.star, onLong = { heldScope = it }) }
                item("every") { Chip(stringResource(R.string.live_every), shown == EVERY_CHANNEL, { group = EVERY_CHANNEL }) }
                // The first countries, and the one chosen: the others are a press away.
                val countries = state.lineup?.countries.orEmpty().filter { it.code != null }
                items(countries.filterIndexed { i, c -> i < 4 || COUNTRY_MARK + c.key == shown }, key = { "c:${it.key}" }) { c -> Chip(c.label(), shown == COUNTRY_MARK + c.key, { group = COUNTRY_MARK + c.key }) }
                if (countries.size > 4) item("countries") { Chip(stringResource(R.string.live_all_countries), false, { choosing = true }) }
                if (locked.hidden.isNotEmpty() && app.people.state.value.childAge == null) item("locked") { Chip(stringResource(R.string.live_locked_folders), false, { navigator.open(Page.FolderCode()) }, Modifier.remembersFocus("locked"), Icons.lock) }
                items(state.groups.filter { it !in pinned }, key = { "g:$it" }) { Chip(it, shown == it, { group = it }, onLong = { heldScope = it }) }
            }
        }
        Notice(state)
        val watch = { channel: Channel -> navigator.open(Page.Watch(channel.id, shown)) }
        if (asGuide) Guide(app, live, state, channels, { navigator.open(Page.Play("$it")) }, watch)
        else if (m.isPhone) ChannelList(live, state, channels, shown, Modifier.fillMaxSize(), {}, { held = it }, watch)
        else {
            var over by remember { mutableStateOf<Channel?>(null) }
            Row(Modifier.fillMaxSize()) {
                ChannelList(live, state, channels, shown, Modifier.width(380.dp).fillMaxHeight(), { over = it }, { held = it }, watch)
                Preview(live, state, (over?.takeIf { it in channels } ?: channels.firstOrNull()), Modifier.weight(1f).fillMaxHeight())
            }
        }
    }
}

/** What is being read, or why the guide is missing, in one quiet line. */
@Composable
private fun Notice(state: LiveState) {
    val text = when {
        state.reading == Reading.CHANNELS -> stringResource(R.string.live_reading_channels)
        state.reading == Reading.GUIDE -> stringResource(R.string.live_reading_guide)
        state.error != null -> stringResource(R.string.live_old_list)
        state.guideError != null -> stringResource(R.string.live_no_guide)
        else -> null
    }
    if (text != null) Text(text, Modifier.padding(horizontal = LocalMetrics.current.margin).padding(top = 8.dp), Palette.secondary, style = Type.small)
}

@Composable
private fun ChannelList(live: LiveTv, state: LiveState, channels: List<Channel>, key: String, modifier: Modifier, onOver: (Channel) -> Unit, onHold: (Channel) -> Unit, onWatch: (Channel) -> Unit) {
    val m = LocalMetrics.current
    val now by rememberNow()
    val list = rememberSaveable(key, saver = androidx.compose.foundation.lazy.LazyListState.Saver) { androidx.compose.foundation.lazy.LazyListState() }
    PageScroll {
        LazyColumn(modifier, list, PaddingValues(start = m.margin - 8.dp, end = if (m.isPhone) m.margin - 8.dp else 8.dp, top = 10.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            itemsIndexed(channels, key = { _, it -> it.id }) { i, channel ->
                val spot = Modifier.remembersFocus("channel:${channel.id}", first = i == 0).onFocusChanged { if (it.isFocused) onOver(channel) }
                ChannelLine(live, state, channel, now, spot, onLong = { onHold(channel) }) { onWatch(channel) }
            }
        }
    }
}

@Composable
private fun ChannelLine(live: LiveTv, state: LiveState, channel: Channel, now: Long, spot: Modifier, onLong: () -> Unit, onClick: () -> Unit) {
    val m = LocalMetrics.current
    val on = rememberProgrammes(live, channel, state.guide).firstOrNull { it.isOn(now) }
    Pressable(onClick, spot.fillMaxWidth(), RoundedCornerShape(12.dp), grows = false, outlined = false, onLongClick = onLong) { focused ->
        val lit = focused && m.isTv
        val ink = if (lit) Palette.onWhite else Palette.text
        val soft = if (lit) Color(0xFF55555B) else Palette.secondary
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Color.Transparent).padding(8.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            if (m.isPhone && on?.picture != null) Box(Modifier.width(132.dp).aspectRatio(16f / 9f)) {
                WebPicture(on.picture, Modifier.fillMaxSize().clip(RoundedCornerShape(10.dp)).background(Palette.surface))
                Logo(channel, on.progress(now), 36.dp, Modifier.align(Alignment.BottomStart).padding(6.dp))
            } else Logo(channel, on?.progress(now), if (m.isTv) 40.dp else 48.dp)
            Column(Modifier.weight(1f), Arrangement.spacedBy(1.dp)) {
                Text(channel.title, color = if (on != null) soft else ink, style = if (on != null) Type.small else Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (on != null) {
                    Text(on.title, color = ink, style = Type.label, maxLines = if (m.isPhone) 2 else 1, overflow = TextOverflow.Ellipsis)
                    if (m.isPhone) Text(stringResource(R.string.live_until, hour(on.stop)), color = soft, style = Type.small)
                }
            }
            if (channel.id in state.favorites) Icon(Icons.star, stringResource(R.string.live_mine), Modifier.size(16.dp), soft)
            if (!m.isPhone && on != null) Text(hour(on.stop), color = soft, style = Type.small)
        }
    }
}

/** The channel's logo on a white disc, inside a ring that shows how far its programme is. */
@Composable
fun Logo(channel: Channel, progress: Float?, size: Dp, modifier: Modifier = Modifier) {
    Box(
        modifier.size(size).drawBehind {
            val line = 3.dp.toPx()
            val box = Size(this.size.width - line, this.size.height - line)
            val stroke = Stroke(line, cap = StrokeCap.Round)
            drawArc(Palette.track, 0f, 360f, false, Offset(line / 2, line / 2), box, style = stroke)
            if (progress != null) drawArc(Palette.progress, -90f, 360f * progress, false, Offset(line / 2, line / 2), box, style = stroke)
        }.padding(4.dp).background(Color.White, CircleShape),
        Alignment.Center,
    ) {
        val initials = @Composable { Text(channel.title.filter { it.isLetterOrDigit() || it == '+' }.take(3).uppercase(), color = Palette.onWhite, style = Type.small, fontSize = 11.sp, maxLines = 1, softWrap = false) }
        if (channel.logo == null) initials()
        else SubcomposeAsyncImage(
            ImageRequest.Builder(LocalContext.current).data(channel.logo).size(160).build(), null, Modifier.fillMaxSize().padding(size / 9),
            contentScale = ContentScale.Fit, error = { Box(Modifier.fillMaxSize(), Alignment.Center) { initials() } },
        )
    }
}

/** A picture from the guide, which comes from anywhere at any size. */
@Composable
fun WebPicture(address: String?, modifier: Modifier) {
    if (address == null) Box(modifier)
    else coil3.compose.AsyncImage(ImageRequest.Builder(LocalContext.current).data(address).size(960, 540).build(), null, modifier, contentScale = ContentScale.Crop)
}

@Composable
fun LiveBadge(modifier: Modifier = Modifier) {
    Text(stringResource(R.string.live_badge), modifier.background(Palette.live, RoundedCornerShape(6.dp)).padding(horizontal = 8.dp, vertical = 3.dp), Color.White, style = Type.small)
}

/** Beside the list on a wide screen. Only words and a picture of the guide: opening the channel would take the subscription's stream. */
@Composable
private fun Preview(live: LiveTv, state: LiveState, channel: Channel?, modifier: Modifier) {
    if (channel == null) return
    val now by rememberNow()
    val programmes = rememberProgrammes(live, channel, state.guide)
    val on = programmes.firstOrNull { it.isOn(now) }
    val next = programmes.filter { it.start > now }.take(3)
    Column(modifier.navigationBarsPadding().padding(start = 20.dp, end = LocalMetrics.current.margin)) {
        Box(Modifier.fillMaxWidth().weight(1f)) {
            if (on?.picture != null) WebPicture(on.picture, Modifier.fillMaxSize().shadeBottom())
            Column(Modifier.align(if (on?.picture != null) Alignment.BottomStart else Alignment.TopStart).padding(bottom = 8.dp), Arrangement.spacedBy(8.dp)) {
                LiveBadge()
                Text(on?.title ?: channel.title, style = Type.hero, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (on != null) {
                    Text(listOfNotNull(on.subtitle, on.category, channel.title, "${hour(on.start)} – ${hour(on.stop)}").joinToString(" · "), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    ProgressLine(on.progress(now), Modifier.widthIn(max = 380.dp).clip(CircleShape))
                    on.about?.let { Text(it, color = Palette.secondary, maxLines = 3, overflow = TextOverflow.Ellipsis) }
                } else Text(stringResource(R.string.live_no_programme), color = Palette.secondary)
            }
        }
        if (next.isNotEmpty()) {
            Text(stringResource(R.string.live_next), Modifier.padding(top = 10.dp, bottom = 8.dp), style = Type.section)
            Row(Modifier.fillMaxWidth().padding(bottom = 20.dp), Arrangement.spacedBy(12.dp)) {
                next.forEach { programme ->
                    Column(Modifier.weight(1f)) {
                        if (next.any { it.picture != null }) {
                            WebPicture(programme.picture, Modifier.fillMaxWidth().aspectRatio(16f / 9f).clip(RoundedCornerShape(10.dp)).background(Palette.surface))
                            Spacer(Modifier.height(6.dp))
                        }
                        Text(hour(programme.start), color = Palette.secondary, style = Type.small)
                        Text(programme.title, style = Type.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                }
                repeat(3 - next.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

/** Every folder in one list, and any channel by its name. A subscription can have hundreds of the first and 50,000 of the second. */
@Composable
private fun Folders(app: TribuneApp, state: LiveState, navigator: Navigator, locked: LockedFolders, onHold: (String) -> Unit, onHoldChannel: (Channel) -> Unit, onPick: (String) -> Unit) {
    val m = LocalMetrics.current
    val live = app.live
    var text by rememberSaveable { mutableStateOf("") }
    val names = remember(state.channels) { arrayOfNulls<String>(state.channels.size) }
    val found by produceState<List<Channel>>(emptyList(), text, state.channels) {
        val asked = plain(text.trim())
        if (asked.length < 2) { value = emptyList(); return@produceState }
        delay(200)
        value = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
            val words = asked.split(' ')
            // Kept from one letter to the next.
            state.channels.filterIndexed { i, c -> val name = names[i] ?: plain(if (c.isRenamed) "${c.name} ${c.provided}" else c.name).also { names[i] = it }; words.all(name::contains) }.take(200)
        }
    }
    val now by rememberNow()
    Column(Modifier.fillMaxSize().underBar().imePadding(), Arrangement.spacedBy(8.dp)) {
        Field(text, { text = it }, stringResource(R.string.live_find_hint), KeyboardType.Text, modifier = Modifier.padding(horizontal = m.margin).widthIn(max = 620.dp), last = true)
        PageScroll {
            LazyColumn(Modifier.fillMaxSize(), rememberLazyListState(), PaddingValues(horizontal = m.margin - 8.dp, vertical = 8.dp)) {
                if (text.trim().length >= 2) {
                    if (found.isEmpty()) item { Text(stringResource(R.string.nothing_found, text.trim()), Modifier.padding(8.dp), Palette.secondary) }
                    items(found, key = { it.id }) { channel ->
                        ChannelLine(live, state, channel, now, Modifier, { onHoldChannel(channel) }) { navigator.open(Page.Watch(channel.id, channel.group ?: EVERY_CHANNEL)) }
                    }
                } else {
                    val countries = state.lineup?.countries.orEmpty()
                    if (countries.any { it.code != null }) {
                        item("countries") { Text(stringResource(R.string.live_countries), Modifier.padding(8.dp), style = Type.section) }
                        items(countries, key = { "c:${it.key}" }) { c -> FolderLine(c.label(), c.stations.size) { onPick(COUNTRY_MARK + c.key) } }
                        item("folders") { Text(stringResource(R.string.live_folders), Modifier.padding(horizontal = 8.dp).padding(top = 18.dp, bottom = 8.dp), style = Type.section) }
                    }
                    if (locked.hidden.isNotEmpty() && app.people.state.value.childAge == null) item("locked") { FolderLine(stringResource(R.string.live_locked_folders), null) { navigator.open(Page.FolderCode()) } }
                    items(state.groups, key = { "f:$it" }) { name -> FolderLine(name, null, { onHold(name) }) { onPick(name) } }
                }
            }
        }
    }
}

@Composable
private fun FolderLine(name: String, count: Int?, onLong: (() -> Unit)? = null, onClick: () -> Unit) {
    Pressable(onClick, Modifier.fillMaxWidth(), grows = false, onLongClick = onLong) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 13.dp), Arrangement.spacedBy(12.dp)) {
            Text(name, Modifier.weight(1f), style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (count != null) Text("$count", color = Palette.secondary, style = Type.small)
        }
    }
}

@Composable
internal fun AddSource(live: LiveTv) {
    var isXtream by rememberSaveable { mutableStateOf(true) }
    // Not saved by the system: a list's address often holds the login.
    var address by remember { mutableStateOf("") }
    var name by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var guide by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    val scope = rememberCoroutineScope()
    val pasted = isXtream && "username=" in address && "password=" in address
    val ready = !busy && address.isNotBlank() && (!isXtream || pasted || (name.isNotBlank() && password.isNotBlank()))
    fun submit() {
        if (!ready) return
        busy = true; error = null
        scope.launch {
            try {
                live.connect((if (isXtream) LiveSource.xtream(address, name, password) else LiveSource.playlist(address, guide)) ?: throw LiveError.NotAList())
            } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
            busy = false
        }
    }
    Column(
        Modifier.fillMaxSize().underBar().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = LocalMetrics.current.margin, vertical = 12.dp),
        Arrangement.spacedBy(10.dp), if (LocalMetrics.current.form == Form.PHONE) Alignment.Start else Alignment.CenterHorizontally,
    ) {
        Text(stringResource(R.string.live_add), style = Type.page)
        Text(stringResource(R.string.live_add_about), Modifier.widthIn(max = 480.dp), Palette.secondary)
        Row(Modifier.padding(vertical = 6.dp), Arrangement.spacedBy(8.dp)) {
            Chip(stringResource(R.string.live_xtream), isXtream, { isXtream = true; error = null }, Modifier.remembersFocus("xtream", first = true))
            Chip(stringResource(R.string.live_m3u), !isXtream, { isXtream = false; error = null })
        }
        Column(Modifier.widthIn(max = 480.dp), Arrangement.spacedBy(10.dp)) {
            Field(address, { address = it }, stringResource(if (isXtream) R.string.live_field_panel else R.string.live_field_list), KeyboardType.Uri, last = pasted, onDone = ::submit)
            if (isXtream && !pasted) {
                Field(name, { name = it }, stringResource(R.string.field_username), KeyboardType.Text)
                Field(password, { password = it }, stringResource(R.string.field_password), KeyboardType.Password, last = true, onDone = ::submit)
            }
            if (!isXtream) Field(guide, { guide = it }, stringResource(R.string.live_field_guide), KeyboardType.Uri, last = true, onDone = ::submit)
            ActionButton(stringResource(if (busy) R.string.live_reading_channels else R.string.live_add_button), ::submit, Modifier.fillMaxWidth(), main = true, enabled = ready)
        }
        error?.let { Text(explain(it), Modifier.widthIn(max = 480.dp), Palette.progress) }
    }
}
