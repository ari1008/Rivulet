// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.manage

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.owner
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.ProgressLine
import com.ari1008.tribune.ui.Switch
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.remembersFocus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val CARD = RoundedCornerShape(14.dp)

/** Who watches what, the requests to answer and the servers' users. Only whoever runs a server sees it. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ManagePage(app: TribuneApp, navigator: Navigator) {
    val manager = app.manager
    val state by manager.state.collectAsStateWithLifecycle()
    var error by remember { mutableStateOf<Throwable?>(null) }
    var busy by remember { mutableStateOf<Int?>(null) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) { manager.load(); while (true) { delay(15_000); manager.refresh() } }
    fun answer(pending: HomeManager.Pending, accept: Boolean) {
        if (busy != null) return
        busy = pending.request.id; error = null
        scope.launch { try { manager.answer(pending, accept) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }; busy = null }
    }
    // The last request answered leaves the remote on nothing.
    val next = remember { FocusRequester() }
    val isTv = LocalMetrics.current.isTv
    var hadRequests by remember { mutableStateOf(false) }
    LaunchedEffect(state.pending.isEmpty()) { if (state.pending.isNotEmpty()) hadRequests = true else if (hadRequests && isTv) runCatching { next.requestFocus() } }
    FormPage(stringResource(R.string.manage), navigator) {
        if (state.servers.any { !it.hasLoaded }) Waiting(Modifier.fillMaxWidth().padding(24.dp))
        val watching = state.servers.flatMap { it.watching }
        if (state.servers.any { it.hasLoaded }) {
            Text(stringResource(R.string.manage_now), style = Type.section)
            if (watching.isEmpty()) Text(stringResource(R.string.manage_nobody), color = Palette.secondary)
            for (one in watching) Column(Modifier.fillMaxWidth().clip(CARD).background(Palette.surface).padding(14.dp), Arrangement.spacedBy(6.dp)) {
                Text(one.title, style = Type.label)
                Text(listOfNotNull(one.user, one.device, stringResource(R.string.manage_paused).takeIf { one.isPaused }).filter { it.isNotEmpty() }.joinToString(" · "), color = Palette.secondary, style = Type.small)
                one.progress?.let { ProgressLine(it, Modifier.padding(top = 2.dp)) }
            }
        }
        if (state.answers) {
            Text(stringResource(R.string.manage_requests), Modifier.padding(top = 16.dp), style = Type.section)
            (error ?: state.requestError)?.let { Text(explain(it), color = Palette.progress) }
            if (state.pending.isEmpty() && state.requestError == null) Text(stringResource(R.string.manage_no_request), color = Palette.secondary)
            for (pending in state.pending) Column(Modifier.fillMaxWidth().clip(CARD).background(Palette.surface).padding(14.dp), Arrangement.spacedBy(10.dp)) {
                val seasons = pending.request.seasonNumbers.takeIf { it.isNotEmpty() }?.let { pluralStringResource(R.plurals.manage_seasons, it.size, it.size, it.joinToString(", ")) }
                Text(listOfNotNull(pending.title.name, pending.title.year).joinToString(" · "), style = Type.label)
                Text(listOfNotNull(pending.request.requestedBy?.displayName?.let { stringResource(R.string.manage_asked_by, it) }, seasons).joinToString(" · "), color = Palette.secondary, style = Type.small)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    ActionButton(stringResource(R.string.manage_accept), { answer(pending, true) }, icon = Icons.check)
                    ActionButton(stringResource(R.string.manage_decline), { answer(pending, false) }, icon = Icons.close)
                }
            }
        }
        for ((i, server) in state.servers.withIndex()) {
            val owner = server.admin.account.owner
            Text(stringResource(R.string.manage_users, server.admin.account.serverName), Modifier.padding(top = 16.dp), style = Type.section)
            server.error?.let { Text(explain(it), color = Palette.progress) }
            for (user in server.users) UserLine(user, server.admin.canLimit(user), Modifier.remembersFocus("$owner|${user.id}", first = user == state.servers.first().users.firstOrNull())) { navigator.open(Page.ManageUser(owner, user.id)) }
            if (server.hasLoaded) ActionButton(stringResource(R.string.manage_add), { navigator.open(Page.NewUser(owner)) }, (if (i == 0) Modifier.focusRequester(next) else Modifier).remembersFocus("add$owner"), Icons.plus)
        }
    }
}

@Composable
private fun UserLine(user: ServerUser, canLimit: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val about = when {
        user.isAdministrator -> stringResource(R.string.manage_admin)
        user.isDisabled -> stringResource(R.string.manage_disabled)
        else -> user.streams?.let { pluralStringResource(R.plurals.manage_screens, it, it) } ?: stringResource(R.string.manage_no_limit)
    }
    Pressable({ if (canLimit) onClick() }, modifier.fillMaxWidth(), CARD, grows = false) { focused ->
        val lit = focused && LocalMetrics.current.isTv
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Palette.surface).padding(14.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(user.name, color = if (lit) Palette.onWhite else Palette.text, style = Type.label)
                Text(about, color = if (lit) Color(0xFF55555B) else Palette.secondary, style = Type.small)
            }
            if (canLimit) Icon(Icons.chevron, null, Modifier.size(20.dp), if (lit) Palette.onWhite else Palette.secondary)
        }
    }
}

/** What one user may do on the server, wherever they sign in. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ManageUserPage(app: TribuneApp, owner: String, id: String, navigator: Navigator) {
    val manager = app.manager
    val state by manager.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { if (manager.state.value.user(owner, id) == null) manager.load() }
    val (server, user) = state.user(owner, id) ?: return Waiting()
    var error by remember { mutableStateOf<Throwable?>(null) }
    // One change at a time: each is made over the last.
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    fun change(work: suspend () -> Unit) {
        if (busy) return
        busy = true; error = null
        scope.launch { try { work() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }; busy = false }
    }
    FormPage(user.name, navigator) {
        Text(stringResource(R.string.manage_user_about, server.admin.account.serverName), color = Palette.secondary)
        error?.let { Text(explain(it), color = Palette.progress) }
        Switch(stringResource(R.string.manage_allowed), stringResource(R.string.manage_allowed_about), !user.isDisabled, Modifier.remembersFocus("allowed", first = true)) { change { manager.disable(server.admin, user, !it) } }
        for (permission in ServerUser.Permission.entries) Switch(stringResource(permission.title), stringResource(permission.about), user.allows(permission), Modifier.remembersFocus(permission.key)) { change { manager.allow(server.admin, user, permission, it) } }
        if (server.admin.limitsStreams) {
            Text(stringResource(R.string.manage_limit), Modifier.padding(top = 16.dp), style = Type.section)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Chip(stringResource(R.string.manage_no_limit), user.streams == null, { change { manager.limit(server.admin, user, null) } }, Modifier.remembersFocus("none"))
                for (count in ServerUser.limits(user.streams)) Chip("$count", user.streams == count, { change { manager.limit(server.admin, user, count) } }, Modifier.remembersFocus("limit$count"))
            }
        }
    }
}

@Composable
fun NewUserPage(app: TribuneApp, owner: String, navigator: Navigator) {
    val state by app.manager.state.collectAsStateWithLifecycle()
    val server = state.servers.firstOrNull { it.admin.account.owner == owner } ?: return LaunchedEffect(Unit) { navigator.back() }
    var name by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<Throwable?>(null) }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val isReady = name.isNotBlank() && password.isNotEmpty() && !busy
    fun submit() {
        if (!isReady) return
        busy = true; error = null
        scope.launch { try { app.manager.add(server.admin, name, password); navigator.back() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }; busy = false }
    }
    FormPage(stringResource(R.string.manage_add), navigator) {
        Text(stringResource(R.string.manage_add_about, server.admin.account.serverName), color = Palette.secondary)
        error?.let { Text(explain(it), color = Palette.progress) }
        Field(name, { name = it }, stringResource(R.string.field_username), KeyboardType.Text, modifier = Modifier.remembersFocus("name", first = true))
        Field(password, { password = it }, stringResource(R.string.field_password), KeyboardType.Password, last = true, onDone = ::submit)
        ActionButton(stringResource(R.string.manage_add_save), ::submit, Modifier.fillMaxWidth(), main = true, enabled = isReady)
    }
}
