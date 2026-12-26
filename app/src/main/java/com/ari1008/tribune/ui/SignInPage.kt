// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.ConnectServer
import com.ari1008.tribune.data.PlexDevice
import com.ari1008.tribune.data.PlexError
import com.ari1008.tribune.data.PlexMember
import com.ari1008.tribune.data.PlexPin
import com.ari1008.tribune.data.PlexSignIn
import com.ari1008.tribune.transfer.ReceiveForm
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

private enum class Way { CONNECT, ADDRESS, PLEX }

@Composable
fun SignInPage(app: TribuneApp) {
    val tv = LocalMetrics.current.isTv
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().imePadding().verticalScroll(rememberScrollState()).padding(24.dp),
        Arrangement.Center, Alignment.CenterHorizontally,
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Image(painterResource(R.drawable.ic_mosaic), null, Modifier.size(if (tv) 44.dp else 60.dp))
            Text(stringResource(R.string.app_name), style = Type.hero)
        }
        Spacer(Modifier.height(10.dp))
        Text(stringResource(R.string.sign_in_intro), Modifier.widthIn(max = 420.dp), Palette.secondary, textAlign = TextAlign.Center)
        Spacer(Modifier.height(if (tv) 14.dp else 26.dp))

        // On a TV the remote starts here. Below the fields, each one passed on the way up would bring the keyboard.
        if (tv) {
            Column(Modifier.widthIn(max = 420.dp).fillMaxWidth()) { ReceiveForm(app) }
            Spacer(Modifier.height(18.dp))
        }
        SignInForms(app)
        if (!tv) {
            Spacer(Modifier.height(26.dp))
            Column(Modifier.widthIn(max = 420.dp).fillMaxWidth()) { ReceiveForm(app) }
        }
    }
}

/** Emby Connect first, since nobody has an address to type there, a server's own address, or Plex. */
@Composable
fun SignInForms(app: TribuneApp, takesFocus: Boolean = false, /** An account with no password would prove nothing. */ needsPassword: Boolean = false, onAccount: (Account) -> Unit = app::signedIn) {
    var way by rememberSaveable { mutableStateOf(Way.CONNECT) }
    val byAddress = way == Way.ADDRESS
    var address by rememberSaveable { mutableStateOf("") }
    var name by rememberSaveable { mutableStateOf("") }
    // Never saved: Android would write it to the disk.
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    var code by remember { mutableStateOf<String?>(null) }
    var waiting by remember { mutableStateOf<Job?>(null) }
    var choices by remember { mutableStateOf<List<ConnectServer>>(emptyList()) }
    val scope = rememberCoroutineScope()

    fun attempt(work: suspend () -> Unit) {
        if (busy) return
        busy = true; error = null
        waiting = scope.launch {
            try { work() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
            busy = false; code = null
        }
    }
    fun submit() = attempt {
        if (byAddress) onAccount(app.signIn.withPassword(address, name, password))
        else {
            val servers = app.signIn.connectServers(name, password)
            if (servers.size == 1) onAccount(app.signIn.withConnect(servers[0])) else choices = servers
        }
    }
    val ready = name.isNotBlank() && (!byAddress || address.isNotBlank()) && (!needsPassword || password.isNotEmpty()) && !busy

    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        val shown = code
        if (shown != null) {
            Text(stringResource(R.string.quick_connect_code), Modifier.widthIn(max = 420.dp), Palette.secondary, textAlign = TextAlign.Center)
            Text(shown, Modifier.padding(vertical = 12.dp), style = Type.hero)
            ActionButton(stringResource(R.string.cancel), { waiting?.cancel(); busy = false; code = null })
        } else if (choices.isNotEmpty()) {
            Text(stringResource(R.string.choose_server), style = Type.section)
            Column(Modifier.widthIn(max = 420.dp).padding(top = 16.dp), Arrangement.spacedBy(10.dp)) {
                choices.forEach { server -> ActionButton(server.name, { attempt { onAccount(app.signIn.withConnect(server)) } }, Modifier.fillMaxWidth(), enabled = !busy) }
                ActionButton(stringResource(R.string.cancel), { choices = emptyList(); error = null }, Modifier.fillMaxWidth())
            }
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Chip(stringResource(R.string.sign_in_connect), way == Way.CONNECT, { way = Way.CONNECT; error = null }, if (takesFocus) Modifier.remembersFocus("connect", first = true) else Modifier)
                Chip(stringResource(R.string.sign_in_address), byAddress, { way = Way.ADDRESS; error = null })
                Chip("Plex", way == Way.PLEX, { way = Way.PLEX; error = null })
            }
            if (way == Way.PLEX) Column(Modifier.widthIn(max = 420.dp).padding(top = 16.dp)) { PlexForm(app, onAccount) }
            else Column(Modifier.widthIn(max = 420.dp).padding(top = 16.dp), Arrangement.spacedBy(10.dp)) {
                if (byAddress) Field(address, { address = it }, stringResource(R.string.field_address), KeyboardType.Uri)
                Field(name, { name = it }, stringResource(if (byAddress) R.string.field_username else R.string.field_email),
                    if (byAddress) KeyboardType.Text else KeyboardType.Email, ContentType.Username)
                Field(password, { password = it }, stringResource(R.string.field_password), KeyboardType.Password, ContentType.Password, last = true, onDone = { if (ready) submit() })
                ActionButton(stringResource(if (busy) R.string.signing_in else R.string.sign_in), ::submit, Modifier.fillMaxWidth(), main = true, enabled = ready)
                if (byAddress) ActionButton(stringResource(R.string.quick_connect), { attempt { onAccount(app.signIn.withQuickConnect(address) { code = it }) } }, Modifier.fillMaxWidth(), enabled = address.isNotBlank() && !busy)
            }
        }
        error?.let { Text(explain(it), Modifier.widthIn(max = 420.dp).padding(top = 14.dp), Palette.progress, textAlign = TextAlign.Center) }
    }
}

/** Plex's own way in: a code typed on plex.tv, then who is watching and which server, when there is a choice. */
@Composable
internal fun PlexForm(app: TribuneApp, onAccount: (Account) -> Unit) {
    var pin by remember { mutableStateOf<PlexPin?>(null) }
    var token by remember { mutableStateOf<String?>(null) }
    var members by remember { mutableStateOf<List<PlexMember>>(emptyList()) }
    var locked by remember { mutableStateOf<PlexMember?>(null) }
    var digits by remember { mutableStateOf("") }
    var servers by remember { mutableStateOf<List<PlexDevice>>(emptyList()) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    var work by remember { mutableStateOf<Job?>(null) }
    val scope = rememberCoroutineScope()
    val browser = LocalUriHandler.current
    val isTv = LocalMetrics.current.isTv

    fun attempt(what: suspend () -> Unit) {
        if (work?.isActive == true) return
        error = null
        work = scope.launch { try { what() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e; pin = null } finally { work = null } }
    }
    suspend fun open(server: PlexDevice) = onAccount(app.plexSignIn.account(server, token!!))
    suspend fun choose() {
        val found = app.plexSignIn.servers(token!!)
        members = emptyList(); locked = null
        when (found.size) { 0 -> throw PlexError.NoServers(); 1 -> open(found[0]); else -> servers = found }
    }
    fun enter(member: PlexMember) = attempt { token = app.plexSignIn.enter(member, digits, token!!); choose() }
    fun start() = attempt {
        servers = emptyList(); members = emptyList(); locked = null; digits = ""
        val made = app.plexSignIn.code()
        pin = made
        token = app.plexSignIn.approved(made)
        pin = null
        members = app.plexSignIn.members(token!!).takeIf { it.size > 1 }.orEmpty()
        if (members.isEmpty()) choose()
    }

    val shown = pin
    val asked = locked
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
        when {
            shown != null -> {
                Text(stringResource(R.string.tracking_type_code, "plex.tv/link"), color = Palette.secondary, textAlign = TextAlign.Center)
                Text(shown.code.uppercase(), style = Type.hero)
                Text(stringResource(R.string.tracking_waiting, "Plex"), color = Palette.secondary)
                if (!isTv) ActionButton(stringResource(R.string.tracking_open, "Plex"), { runCatching { browser.openUri(PlexSignIn.page(shown.code)) } }, Modifier.fillMaxWidth(), main = true)
                ActionButton(stringResource(R.string.cancel), { work?.cancel(); pin = null }, Modifier.fillMaxWidth())
            }
            asked != null -> {
                Text(stringResource(R.string.plex_pin, asked.title), color = Palette.secondary, textAlign = TextAlign.Center)
                Field(digits, { digits = it.filter(Char::isDigit).take(4) }, stringResource(R.string.plex_pin_hint), KeyboardType.NumberPassword, last = true, onDone = { enter(asked) })
                ActionButton(stringResource(R.string.sign_in), { enter(asked) }, Modifier.fillMaxWidth(), main = true, enabled = digits.length == 4 && work == null)
                ActionButton(stringResource(R.string.cancel), { locked = null; digits = ""; error = null }, Modifier.fillMaxWidth())
            }
            members.isNotEmpty() -> {
                Text(stringResource(R.string.plex_who), style = Type.section)
                members.forEach { member -> ActionButton(member.title, { if (member.hasPin) { digits = ""; error = null; locked = member } else enter(member) }, Modifier.fillMaxWidth(), enabled = work == null) }
            }
            servers.isNotEmpty() -> {
                Text(stringResource(R.string.choose_server), style = Type.section)
                servers.forEach { server -> ActionButton(server.name, { attempt { open(server) } }, Modifier.fillMaxWidth(), enabled = work == null) }
            }
            else -> {
                Text(stringResource(R.string.plex_about), color = Palette.secondary, textAlign = TextAlign.Center)
                ActionButton(stringResource(if (work != null) R.string.signing_in else R.string.plex_start), ::start, Modifier.fillMaxWidth(), main = true, enabled = work == null)
            }
        }
        error?.let { Text(explain(it), color = Palette.progress, textAlign = TextAlign.Center) }
    }
}

@Composable
fun Field(
    value: String, onChange: (String) -> Unit, hint: String, type: KeyboardType, fills: ContentType? = null,
    modifier: Modifier = Modifier, last: Boolean = false, onDone: () -> Unit = {},
) {
    var focused by remember { mutableStateOf(false) }
    val tv = LocalMetrics.current.isTv
    val focus = LocalFocusManager.current
    val shape = RoundedCornerShape(12.dp)
    BasicTextField(
        value, onChange,
        modifier.fillMaxWidth().onFocusChanged { focused = it.isFocused }
            // A remote's Up and Down leave the field: some keyboards keep them for the text.
            .onPreviewKeyEvent { event ->
                val way = when (event.key) { Key.DirectionUp -> FocusDirection.Up; Key.DirectionDown -> FocusDirection.Down; else -> null }
                tv && way != null && event.type == KeyEventType.KeyDown && focus.moveFocus(way)
            }
            .semantics { contentDescription = hint; if (fills != null) contentType = fills }
            .background(Palette.surface, shape).border(if (focused) 2.dp else 0.dp, if (focused) Color.White else Color.Transparent, shape)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        textStyle = Type.body.copy(color = Palette.text), singleLine = true, cursorBrush = SolidColor(Palette.progress),
        visualTransformation = if (type == KeyboardType.Password || type == KeyboardType.NumberPassword) PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = type, imeAction = if (last) ImeAction.Done else ImeAction.Next),
        keyboardActions = KeyboardActions(onDone = { onDone() }, onSearch = { onDone() }),
        decorationBox = { field ->
            Box(contentAlignment = Alignment.CenterStart) {
                if (value.isEmpty()) Text(hint, color = Palette.secondary, maxLines = 1)
                field()
            }
        },
    )
}
