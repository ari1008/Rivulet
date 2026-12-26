// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.people.subscriptionHere
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type
import android.text.format.Formatter
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import com.ari1008.tribune.live.dayName
import com.ari1008.tribune.live.hour
import com.ari1008.tribune.player.RecordedId
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.ProgressLine
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.remembersFocus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** What will record, what does, and what was: on this device and on Dispatcharr. */
@Composable
fun RecordingsPage(app: TribuneApp, navigator: Navigator) {
    val m = LocalMetrics.current
    val context = LocalContext.current
    val shield by app.adults.shield.collectAsStateWithLifecycle()
    val locked by app.folderLock.state.collectAsStateWithLifecycle()
    val allPlans by app.recordings.plans.collectAsStateWithLifecycle()
    val all by app.recordings.all.collectAsStateWithLifecycle()
    val subscription = subscriptionHere(app)
    val plans = allPlans.filter { it.who == subscription.who }
    val every = all.filter { it.who == subscription.who }
    val people by app.people.state.collectAsStateWithLifecycle()
    val live by app.live.state.collectAsStateWithLifecycle()
    val server by app.dispatcharr.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { app.live.open(); while (true) { app.dispatcharr.refresh(); delay(30_000) } }
    val own = every.filter { !it.channel.isHidden(shield, locked.hidden) }
    val running = own.filter { it.isRunning }
    val now = System.currentTimeMillis()
    val waiting = plans.filter { p -> !p.channel.isHidden(shield, locked.hidden) && running.none { it.plan == p.id } }.sortedBy { it.window(now)?.start ?: Long.MAX_VALUE }
    // A channel the lock hides is not in the list: what it recorded on the server is not named either.
    val shown = remember(live.channels) { live.channels.mapTo(HashSet()) { it.id } }
    val hidesAdults by app.adults.locksSomething.collectAsStateWithLifecycle()
    val hidesSome = hidesAdults || locked.hidden.isNotEmpty()
    val showsServer = subscription.isHome && people.childAge == null && (people.isManager || server.link != null)
    val there = if (!showsServer) emptyList() else server.recordings.filter { it.channelId == null || live.channels.isEmpty() || it.channelId in shown || !hidesSome }
    val first = remember { running.firstOrNull()?.id ?: own.filter { it.isPlayable }.maxByOrNull { it.start }?.id ?: "recorder" }
    var asking by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    val scope = rememberCoroutineScope()
    fun onServer(work: suspend () -> Unit) { asking = null; scope.launch { try { error = null; work() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e } } }

    Column(Modifier.fillMaxSize().statusBarsPadding().padding(top = 16.dp), Arrangement.spacedBy(8.dp)) {
        PageHeader(stringResource(R.string.recordings), navigator::back)
        PageScroll {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 8.dp, m.margin, 32.dp)) {
                error?.let { item("error") { Text(explain(it), Modifier.padding(vertical = 8.dp), Palette.progress) } }
                if (own.isEmpty() && waiting.isEmpty() && there.isEmpty()) item("none") { Text(stringResource(R.string.recordings_none), Modifier.padding(vertical = 16.dp).widthIn(max = 620.dp), Palette.secondary) }

                section("running", R.string.recording_now, running) { r ->
                    Line(r.title, listOf(r.channel.name, stringResource(R.string.recording_until, hour(r.until)), Formatter.formatShortFileSize(context, r.bytes)).joinToString(" · "), isLive = true, key = r.id, isFirst = first == r.id,
                        onOpen = { navigator.open(Page.Watch(r.channel.id, r.channel.group.orEmpty())) }) { RoundButton(Icons.stop, stringResource(R.string.recording_stop), { app.recordings.stop(r.id) }, size = 40.dp) }
                }
                section("plans", R.string.recordings_planned, waiting) { p ->
                    val window = p.window(now)
                    Line(p.title, listOfNotNull(window?.let { "${dayName(p.core(it).start)} ${hour(p.core(it).start)} – ${hour(p.core(it).end)}" }, p.channel.name, stringResource(R.string.record_repeats).takeIf { p.weekdays.isNotEmpty() }).joinToString(" · "), key = p.id) {
                        RoundButton(Icons.delete, stringResource(R.string.cancel), { app.recordings.cancel(p) }, size = 40.dp)
                    }
                }
                section("own", R.string.recordings_here, own.filter { !it.isRunning }.sortedByDescending { it.start }) { r ->
                    Line(r.title, listOfNotNull("${date(context, r.start)} ${hour(r.start)}", r.channel.name.ifEmpty { null }, Formatter.formatShortFileSize(context, r.bytes).takeIf { r.bytes > 0 }, note(r)).joinToString(" · "), key = r.id, isFirst = first == r.id,
                        progress = r.share.takeIf { r.state == RecordingState.COPYING }, isBad = r.state == RecordingState.FAILED, onOpen = if (r.isPlayable) ({ navigator.open(Page.Play(RecordedId.here(r.id))) }) else null) {
                        if (asking == r.id) ActionButton(stringResource(R.string.remove), { app.recordings.delete(r.id); asking = null }, main = true)
                        else {
                            if (r.state == RecordingState.FAILED && r.server != null) RoundButton(Icons.replay, stringResource(R.string.retry), { app.recordings.retry(r.id) }, size = 40.dp)
                            if (app.recordings.canRepair(r, live.channels.firstOrNull { it.id == r.channel.id }, now)) RoundButton(Icons.replay, stringResource(R.string.recording_repair), { app.recordings.repair(r.id) }, size = 40.dp)
                            RoundButton(Icons.delete, stringResource(R.string.remove), { asking = r.id }, size = 40.dp)
                        }
                    }
                }

                if (showsServer) item("server") { Text("Dispatcharr", Modifier.padding(top = 24.dp, bottom = 6.dp), style = Type.section) }
                if (!showsServer) Unit
                else if (server.link == null) item("link") {
                    Column(Modifier.widthIn(max = 620.dp), Arrangement.spacedBy(10.dp)) {
                        Text(stringResource(R.string.dispatcharr_about), color = Palette.secondary)
                        ActionButton(stringResource(R.string.dispatcharr_connect), { navigator.open(Page.Recorder) }, Modifier.remembersFocus("recorder", first == "recorder"))
                    }
                } else {
                    server.error?.let { item("serverError") { Text(explain(it), Modifier.padding(vertical = 6.dp).widthIn(max = 620.dp), Palette.progress) } }
                    if (server.wasRead && server.recordings.isEmpty()) item("serverNone") { Text(stringResource(R.string.dispatcharr_none), Modifier.padding(vertical = 6.dp), Palette.secondary) }
                    items(there.filter { !it.isOver }, key = { "s${it.id}" }) { r ->
                        val isOn = r.isOn(now)
                        Line(r.title.ifEmpty { r.channelName.orEmpty() }, listOfNotNull("${dayName(r.start)} ${hour(r.start)} – ${hour(r.end)}", r.channelName).joinToString(" · "), isLive = isOn, key = "s${r.id}") {
                            RoundButton(if (isOn) Icons.stop else Icons.delete, stringResource(if (isOn) R.string.recording_stop else R.string.cancel), { onServer { app.dispatcharr.remove(r) } }, size = 40.dp)
                        }
                    }
                    items(there.filter { it.isOver }.sortedByDescending { it.start }, key = { "s${it.id}" }) { r ->
                        val isReady = r.state == ServerRecording.State.READY
                        val note = when { r.state == ServerRecording.State.PREPARING -> R.string.dispatcharr_preparing; r.state == ServerRecording.State.FAILED -> R.string.recording_failed; r.isCutShort -> R.string.recording_cut; else -> null }
                        Line(r.title.ifEmpty { r.channelName.orEmpty() }, listOfNotNull("${date(context, r.start)} ${hour(r.start)}", r.channelName, r.bytes?.takeIf { it > 0 }?.let { Formatter.formatShortFileSize(context, it) }, note?.let { stringResource(it) }).joinToString(" · "), key = "s${r.id}",
                            isBad = r.state == ServerRecording.State.FAILED, onOpen = if (isReady) ({ navigator.open(Page.Play(RecordedId.server(r.id))) }) else null) {
                            if (asking == "s${r.id}") ActionButton(stringResource(R.string.dispatcharr_erase), { onServer { app.dispatcharr.remove(r) } }, main = true)
                            else {
                                val copy = every.firstOrNull { it.server == r.id && it.start == r.start }
                                if (isReady && copy == null) RoundButton(Icons.download, stringResource(R.string.download), { app.recordings.copy(r, live.channels.firstOrNull { it.id == r.channelId }?.let(::ChannelRef) ?: ChannelRef(r.channelId.orEmpty(), r.channelName.orEmpty())) }, size = 40.dp)
                                RoundButton(Icons.delete, stringResource(R.string.dispatcharr_erase), { asking = "s${r.id}" }, size = 40.dp)
                            }
                        }
                    }
                    if (server.rules.isNotEmpty()) item("rules") { Text(stringResource(R.string.dispatcharr_rules), Modifier.padding(top = 18.dp, bottom = 6.dp), style = Type.label) }
                    items(server.rules, key = { "r$it" }) { rule ->
                        Line(rule.title ?: rule.tvgId, stringResource(if (rule.onlyNew) R.string.record_new else R.string.record_series), key = "r$rule") { RoundButton(Icons.delete, stringResource(R.string.remove), { onServer { app.dispatcharr.remove(rule) } }, size = 40.dp) }
                    }
                    if (people.isManager) item("manage") { ActionButton(stringResource(R.string.dispatcharr_manage), { navigator.open(Page.Recorder) }, Modifier.padding(top = 14.dp).remembersFocus("recorder")) }
                }
                item("room") { Text(stringResource(R.string.recordings_room, Formatter.formatShortFileSize(context, every.sumOf { it.bytes }), Formatter.formatShortFileSize(context, app.recordings.freeSpace)), Modifier.padding(top = 26.dp), Palette.secondary, style = Type.small) }
            }
        }
    }
}

private fun date(context: android.content.Context, time: Long): String = android.text.format.DateFormat.getMediumDateFormat(context).format(java.util.Date(time))

private fun <T> LazyListScope.section(id: String, name: Int, list: List<T>, line: @Composable (T) -> Unit) {
    if (list.isEmpty()) return
    item(id) { Text(stringResource(name), Modifier.padding(top = 18.dp, bottom = 6.dp), style = Type.section) }
    items(list.size, key = { "$id${(list[it] as? Recording)?.id ?: (list[it] as? RecordingPlan)?.id}" }) { line(list[it]) }
}

@Composable
private fun note(r: Recording): String? = when (r.state) {
    RecordingState.CUT -> stringResource(R.string.recording_cut)
    RecordingState.COPYING -> r.share?.let { "${(it * 100).toInt()} %" } ?: if (r.bytes > 0) null else stringResource(R.string.download_waiting)
    RecordingState.FAILED -> stringResource(when (r.trouble) {
        RecordingTrouble.NO_SPACE -> R.string.download_no_space
        RecordingTrouble.NO_CHANNEL -> R.string.recording_no_channel
        RecordingTrouble.REFUSED -> if (r.server != null) R.string.recording_failed else R.string.recording_refused
        RecordingTrouble.ENCRYPTED -> R.string.recording_encrypted
        RecordingTrouble.SERVER_GONE -> R.string.dispatcharr_gone
        RecordingTrouble.KEY_REFUSED -> R.string.dispatcharr_key_refused
        RecordingTrouble.NO_ANSWER -> if (r.server != null) R.string.dispatcharr_unreachable else R.string.recording_no_answer
        RecordingTrouble.MISSED -> R.string.recording_missed
        null -> R.string.recording_failed
    })
    else -> null
}

@Composable
private fun Line(title: String, about: String, key: String, isLive: Boolean = false, progress: Float? = null, isBad: Boolean = false, isFirst: Boolean = false, onOpen: (() -> Unit)? = null, buttons: @Composable () -> Unit) {
    Row(Modifier.widthIn(max = 860.dp).fillMaxWidth().padding(vertical = 4.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
        val words = @Composable {
            Row(Modifier.fillMaxWidth().padding(if (LocalMetrics.current.isTv) 12.dp else 0.dp, 6.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                if (isLive) RecordingDot()
                Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
                    Text(title, style = Type.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(about, color = if (isBad) Palette.progress else Palette.secondary, style = Type.small)
                    if (progress != null) ProgressLine(progress, Modifier.padding(top = 3.dp).clip(CircleShape))
                }
            }
        }
        if (onOpen != null) Pressable(onOpen, Modifier.weight(1f).remembersFocus(key, isFirst), grows = false) { words() } else Box(Modifier.weight(1f)) { words() }
        buttons()
    }
}

@Composable
fun RecordingDot() {
    Text(stringResource(R.string.recording_badge), Modifier.background(Palette.live, CircleShape).padding(horizontal = 10.dp, vertical = 3.dp), androidx.compose.ui.graphics.Color.White, style = Type.small)
}

/** The person's own Dispatcharr: its address, and its key or the account that gives it. */
@Composable
fun RecorderPage(app: TribuneApp, navigator: Navigator) {
    val state by app.dispatcharr.state.collectAsStateWithLifecycle()
    var address by remember { mutableStateOf("") }
    var name by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var key by remember { mutableStateOf("") }
    var byKey by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    val scope = rememberCoroutineScope()
    val ready = !busy && address.isNotBlank() && if (byKey) key.isNotBlank() else name.isNotBlank() && password.isNotEmpty()
    fun connect() {
        if (!ready) return
        busy = true; error = null
        scope.launch {
            try { app.dispatcharr.connect(address, name, password, if (byKey) key else ""); navigator.back() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
            busy = false
        }
    }
    PageScroll {
        Column(Modifier.fillMaxSize().statusBarsPadding().imePadding().verticalScroll(rememberScrollState()).padding(top = 16.dp, bottom = 24.dp), Arrangement.spacedBy(14.dp)) {
            PageHeader("Dispatcharr", navigator::back)
            Column(Modifier.padding(horizontal = LocalMetrics.current.margin).widthIn(max = 520.dp), Arrangement.spacedBy(10.dp)) {
                Text(stringResource(R.string.dispatcharr_about), color = Palette.secondary)
                val link = state.link
                if (link != null) {
                    Text(stringResource(R.string.dispatcharr_connected, link.address.substringAfter("://").trimEnd('/')), style = Type.label)
                    state.error?.let { Text(explain(it), color = Palette.progress) }
                    ActionButton(stringResource(R.string.dispatcharr_disconnect), app.dispatcharr::disconnect, Modifier.remembersFocus("off", first = true))
                } else {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Chip(stringResource(R.string.dispatcharr_account), !byKey, { byKey = false; error = null }, Modifier.remembersFocus("account", first = true))
                        Chip(stringResource(R.string.dispatcharr_key), byKey, { byKey = true; error = null })
                    }
                    // Above the fields: the keyboard covers what is under them.
                    error?.let { Text(explain(it), color = Palette.progress) }
                    Field(address, { address = it }, stringResource(R.string.dispatcharr_address), KeyboardType.Uri)
                    if (byKey) Field(key, { key = it }, stringResource(R.string.dispatcharr_key), KeyboardType.Password, last = true, onDone = ::connect)
                    else {
                        Field(name, { name = it }, stringResource(R.string.field_username), KeyboardType.Text)
                        Field(password, { password = it }, stringResource(R.string.field_password), KeyboardType.Password, last = true, onDone = ::connect)
                        Text(stringResource(R.string.dispatcharr_password_about), color = Palette.secondary, style = Type.small)
                    }
                    ActionButton(stringResource(if (busy) R.string.online_connecting else R.string.dispatcharr_connect), ::connect, Modifier.fillMaxWidth(), main = true, enabled = ready)
                }
            }
        }
    }
}
