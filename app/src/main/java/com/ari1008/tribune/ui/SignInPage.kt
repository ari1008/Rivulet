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
import com.ari1008.tribune.data.ConnectServer
import com.ari1008.tribune.transfer.ReceiveForm
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** Emby Connect first, since nobody has an address to type there, or a server's own address. */
@Composable
fun SignInPage(app: TribuneApp) {
    var byAddress by rememberSaveable { mutableStateOf(false) }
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
        if (byAddress) app.signedIn(app.signIn.withPassword(address, name, password))
        else {
            val servers = app.signIn.connectServers(name, password)
            if (servers.size == 1) app.signedIn(app.signIn.withConnect(servers[0])) else choices = servers
        }
    }
    val ready = name.isNotBlank() && (!byAddress || address.isNotBlank()) && !busy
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

        val shown = code
        if (shown != null) {
            Text(stringResource(R.string.quick_connect_code), Modifier.widthIn(max = 420.dp), Palette.secondary, textAlign = TextAlign.Center)
            Text(shown, Modifier.padding(vertical = 12.dp), style = Type.hero)
            ActionButton(stringResource(R.string.cancel), { waiting?.cancel(); busy = false; code = null })
        } else if (choices.isNotEmpty()) {
            Text(stringResource(R.string.choose_server), style = Type.section)
            Column(Modifier.widthIn(max = 420.dp).padding(top = 16.dp), Arrangement.spacedBy(10.dp)) {
                choices.forEach { server -> ActionButton(server.name, { attempt { app.signedIn(app.signIn.withConnect(server)) } }, Modifier.fillMaxWidth(), enabled = !busy) }
                ActionButton(stringResource(R.string.cancel), { choices = emptyList(); error = null }, Modifier.fillMaxWidth())
            }
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Chip(stringResource(R.string.sign_in_connect), !byAddress, { byAddress = false; error = null })
                Chip(stringResource(R.string.sign_in_address), byAddress, { byAddress = true; error = null })
            }
            Column(Modifier.widthIn(max = 420.dp).padding(top = 16.dp), Arrangement.spacedBy(10.dp)) {
                if (byAddress) Field(address, { address = it }, stringResource(R.string.field_address), KeyboardType.Uri)
                Field(name, { name = it }, stringResource(if (byAddress) R.string.field_username else R.string.field_email),
                    if (byAddress) KeyboardType.Text else KeyboardType.Email, ContentType.Username)
                Field(password, { password = it }, stringResource(R.string.field_password), KeyboardType.Password, ContentType.Password, last = true, onDone = { if (ready) submit() })
                ActionButton(stringResource(if (busy) R.string.signing_in else R.string.sign_in), ::submit, Modifier.fillMaxWidth(), main = true, enabled = ready)
                if (byAddress) ActionButton(stringResource(R.string.quick_connect), { attempt { app.signedIn(app.signIn.withQuickConnect(address) { code = it }) } }, Modifier.fillMaxWidth(), enabled = address.isNotBlank() && !busy)
            }
        }
        Spacer(Modifier.height(26.dp))
        Column(Modifier.widthIn(max = 420.dp).fillMaxWidth()) { ReceiveForm(app) }
        error?.let { Text(explain(it), Modifier.widthIn(max = 420.dp).padding(top = 14.dp), Palette.progress, textAlign = TextAlign.Center) }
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
