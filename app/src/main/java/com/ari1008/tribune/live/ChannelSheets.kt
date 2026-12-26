// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.recording.RecordSheet
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.Type

/** A small window over the page. Its first line takes the remote. */
@Composable
internal fun SheetFrame(title: String, about: String?, onClose: () -> Unit, content: @Composable (FocusRequester) -> Unit) {
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            Modifier.padding(16.dp).widthIn(max = 460.dp).fillMaxWidth().background(Palette.surface, RoundedCornerShape(18.dp)).verticalScroll(rememberScrollState()).padding(vertical = 18.dp, horizontal = 12.dp), Arrangement.spacedBy(2.dp),
        ) {
            Text(title, Modifier.padding(horizontal = 8.dp), style = Type.page, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (about != null) Text(about, Modifier.padding(horizontal = 8.dp).padding(bottom = 8.dp), Palette.secondary, style = Type.small)
            content(first)
        }
    }
}

@Composable
internal fun SheetLine(text: String, icon: ImageVector?, modifier: Modifier = Modifier, isOn: Boolean = false, onClick: () -> Unit) {
    Pressable(onClick, modifier.fillMaxWidth().semantics { selected = isOn }, RoundedCornerShape(12.dp), grows = false, outlined = false) { focused ->
        val lit = focused && LocalMetrics.current.isTv
        val ink = if (lit) Palette.onWhite else Palette.text
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Color.Transparent).padding(horizontal = 8.dp, vertical = 12.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            if (icon != null) Icon(icon, null, Modifier.size(22.dp), ink)
            Text(text, Modifier.weight(1f), ink, style = Type.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (isOn) Icon(Icons.check, null, Modifier.size(20.dp), ink)
        }
    }
}

/** Types a name for a list or a channel. An empty one is refused unless [allowsEmpty], which gives a channel its first name back. */
@Composable
internal fun NameSheet(title: String, about: String?, first: String, hint: String, allowsEmpty: Boolean = false, onClose: () -> Unit, onDone: (String) -> Unit) {
    var text by remember { mutableStateOf(first) }
    fun submit() { if (allowsEmpty || text.isNotBlank()) onDone(text.trim()) }
    SheetFrame(title, about, onClose) { focus ->
        Column(Modifier.padding(horizontal = 8.dp), Arrangement.spacedBy(12.dp)) {
            Field(text, { text = it.take(60) }, hint, KeyboardType.Text, modifier = Modifier.focusRequester(focus), last = true, onDone = ::submit)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(R.string.live_save), ::submit, main = true, enabled = allowsEmpty || text.isNotBlank())
                ActionButton(stringResource(R.string.cancel), onClose)
            }
        }
    }
}

private enum class Asking { NOTHING, LIST, NAME, RECORD }

/** What can be done with a channel, from a long press. [scope] is the page it was opened from, and [shown] its channels. */
@Composable
internal fun ChannelSheet(app: TribuneApp, navigator: Navigator, channel: Channel, scope: String, shown: List<Channel>, onClose: () -> Unit) {
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    var asking by remember { mutableStateOf(Asking.NOTHING) }
    when (asking) {
        Asking.LIST -> return NameSheet(stringResource(R.string.live_new_list), null, "", stringResource(R.string.live_list_name), onClose = onClose) { name -> live.choose { it.withList(name, channel.id) ?: it }; onClose() }
        Asking.NAME -> return NameSheet(stringResource(R.string.live_rename), stringResource(R.string.live_rename_about, channel.provided), channel.title, channel.provided, allowsEmpty = true, onClose = onClose) { name -> live.choose { it.renamed(channel, if (name == ChannelName.title(channel.provided)) "" else name) }; onClose() }
        Asking.RECORD -> return RecordSheet(app, channel, live.known(channel)?.firstOrNull { it.isOn(System.currentTimeMillis()) }, onClose)
        Asking.NOTHING -> Unit
    }
    val list = state.choices.lists.firstOrNull { scope == LIST_MARK + it.id }
    SheetFrame(channel.title, listOfNotNull(channel.provided.takeIf { it != channel.title }, channel.group).joinToString(" · ").ifEmpty { null }, onClose) { first ->
        SheetLine(stringResource(R.string.live_watch_channel), Icons.play, Modifier.focusRequester(first)) { onClose(); navigator.open(Page.Watch(channel.id, scope)) }
        // In a country, another copy of the station can be the one that keeps the past.
        val keeper = channel.takeIf { it.archive != null } ?: shown.firstOrNull { it.id == channel.id && it.archive != null }
        if (keeper != null) SheetLine(stringResource(R.string.live_catch_up), Icons.replay) { onClose(); navigator.open(Page.CatchUp(keeper.replayId)) }
        SheetLine(stringResource(R.string.record), Icons.record) { asking = Asking.RECORD }
        SheetLine(stringResource(R.string.live_mine), if (channel.id in state.favorites) Icons.star else Icons.starOutline, isOn = channel.id in state.favorites) { live.toggleFavorite(channel) }
        for (l in state.choices.lists) SheetLine(l.name, Icons.list, isOn = channel.id in l.channels) { live.choose { it.toggled(channel.id, l.id) } }
        SheetLine(stringResource(R.string.live_new_list), Icons.plus) { asking = Asking.LIST }
        if (list != null && channel.id in list.channels) {
            val ids = shown.map { it.id }
            val place = ids.indexOf(channel.id)
            if (place > 0) SheetLine(stringResource(R.string.live_move_up), Icons.up) { live.choose { it.moved(channel.id, list.id, -1, ids) } }
            if (place in 0 until ids.lastIndex) SheetLine(stringResource(R.string.live_move_down), Icons.down) { live.choose { it.moved(channel.id, list.id, 1, ids) } }
        }
        SheetLine(stringResource(R.string.live_rename), Icons.edit) { asking = Asking.NAME }
    }
}

/** A list the person made, or a folder of the subscription. */
@Composable
internal fun ScopeSheet(app: TribuneApp, navigator: Navigator, scope: String, onClose: () -> Unit) {
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    val locked by app.folderLock.state.collectAsStateWithLifecycle()
    var naming by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf(false) }
    if (scope.startsWith(LIST_MARK)) {
        val list = state.choices.lists.firstOrNull { scope == LIST_MARK + it.id } ?: return onClose()
        if (naming) return NameSheet(stringResource(R.string.live_rename_list), null, list.name, stringResource(R.string.live_list_name), onClose = onClose) { name -> live.choose { it.renamedList(list.id, name) }; onClose() }
        return SheetFrame(list.name, null, onClose) { first ->
            SheetLine(stringResource(R.string.live_rename_list), Icons.edit, Modifier.focusRequester(first)) { naming = true }
            SheetLine(stringResource(if (removing) R.string.live_remove_list_sure else R.string.live_remove_list), Icons.delete) { if (removing) { live.choose { it.withoutList(list.id) }; onClose() } else removing = true }
        }
    }
    val isPinned = scope in state.choices.pins
    SheetFrame(scope, null, onClose) { first ->
        SheetLine(stringResource(if (isPinned) R.string.live_unpin else R.string.live_pin), if (isPinned) Icons.star else Icons.starOutline, Modifier.focusRequester(first)) { live.choose { it.pinned(scope) }; onClose() }
        // One code for the home, which the first person keeps.
        if (!peopleHere(app).isManager) return@SheetFrame
        if (scope in locked.folders) SheetLine(stringResource(R.string.live_unlock_folder), Icons.lock) { app.folderLock.unlock(scope); onClose() }
        else SheetLine(stringResource(R.string.live_lock_folder), Icons.lock) { onClose(); if (app.folderLock.needsCode) navigator.open(Page.FolderCode(scope)) else app.folderLock.lock(scope) }
    }
}

/** A programme that is over or not on yet: what it is, and what can be done with it. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ProgrammeSheet(app: TribuneApp, channel: Channel, programme: Programme, onClose: () -> Unit, onRecord: () -> Unit, onReplay: (ReplayId) -> Unit, onWatch: () -> Unit) {
    val now = remember { System.currentTimeMillis() }
    val replays = channel.keeps(programme, now)
    val isOver = programme.stop <= now
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.padding(16.dp).widthIn(max = 520.dp).background(Palette.surface, RoundedCornerShape(18.dp)).verticalScroll(rememberScrollState()).padding(20.dp), Arrangement.spacedBy(10.dp)) {
            Text(programme.title, style = Type.page)
            Text(listOfNotNull(dayName(programme.start), "${hour(programme.start)} – ${hour(programme.stop)}", channel.title, programme.category).joinToString(" · "), color = Palette.secondary, style = Type.label)
            programme.about?.let { Text(it, maxLines = 8, overflow = TextOverflow.Ellipsis) }
            FlowRow(Modifier.padding(top = 6.dp), Arrangement.spacedBy(10.dp), Arrangement.spacedBy(10.dp)) {
                if (replays) ActionButton(stringResource(R.string.live_from_start), { onReplay(ReplayId(channel.replayId, programme.start, programme.stop, programme.title)) }, Modifier.focusRequester(focus), Icons.replay, main = true)
                ActionButton(stringResource(R.string.live_watch_channel), onWatch, if (replays) Modifier else Modifier.focusRequester(focus), main = !replays)
                if (!isOver) ActionButton(stringResource(R.string.record), onRecord, icon = Icons.record)
                else if (replays) ActionButton(stringResource(R.string.live_keep_copy), { app.recordings.copyReplay(channel, programme.title, programme.start, programme.stop); onClose() }, icon = Icons.download)
                ActionButton(stringResource(R.string.cancel), onClose)
            }
        }
    }
}
