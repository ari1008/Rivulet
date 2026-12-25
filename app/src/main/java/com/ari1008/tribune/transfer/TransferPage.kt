// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.transfer

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalFocusMemory
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.remembersFocus

@Composable
private fun rememberTransfer(app: TribuneApp): Transfer {
    val scope = rememberCoroutineScope()
    val transfer = remember { Transfer(app, scope) }
    DisposableEffect(transfer) { onDispose(transfer::stop) }
    return transfer
}

/** Gives this device's settings to another one. */
@Composable
fun SendPage(app: TribuneApp, navigator: Navigator) {
    val transfer = rememberTransfer(app)
    val state by transfer.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val near = remember { NearDevices(context) }
    DisposableEffect(near) { onDispose(near::close) }
    val found by near.found.collectAsStateWithLifecycle()
    var withSignIns by remember { mutableStateOf(true) }
    var address by remember { mutableStateOf("") }
    var isTyping by remember { mutableStateOf(false) }
    FormPage(stringResource(R.string.transfer_send), navigator) { Stage(state) {
        val done = state as? TransferState.Done
        if (done != null) { Text(stringResource(R.string.transfer_sent, done.other), style = Type.section); ActionButton(stringResource(R.string.back), navigator::back, Modifier.remembersFocus("done", first = true)) }
        else if (!Progress(state, transfer, isReceiving = false)) {
            Text(stringResource(R.string.transfer_send_about), color = Palette.secondary)
            SheetLine(stringResource(R.string.transfer_accounts), Icons.lock, isOn = withSignIns) { withSignIns = !withSignIns }
            Text(stringResource(R.string.transfer_accounts_about), color = Palette.secondary, style = Type.small)
            Text(stringResource(R.string.transfer_devices), Modifier.padding(top = 10.dp), style = Type.section)
            if (found.isEmpty()) Text(stringResource(R.string.transfer_looking), color = Palette.secondary)
            for ((at, device) in found.withIndex()) ActionButton(device.name, { transfer.send(device, withSignIns) }, Modifier.remembersFocus(device.name, first = at == 0))
            if (isTyping) {
                val typed = Transfer.typed(address)
                fun go() { typed?.let { transfer.send(it, withSignIns) } }
                Field(address, { address = it }, stringResource(R.string.transfer_address), KeyboardType.Uri, last = true, onDone = ::go)
                ActionButton(stringResource(R.string.transfer_go), ::go, main = true, enabled = typed != null)
            } else ActionButton(stringResource(R.string.transfer_type), { isTyping = true }, Modifier.remembersFocus("type", first = found.isEmpty()))
        }
    } }
}

/** Takes the settings of another device. Also offered before any sign-in: on a TV nothing has to be typed. */
@Composable
fun ReceiveForm(app: TribuneApp) {
    val transfer = rememberTransfer(app)
    val state by transfer.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    Stage(state) { Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        val done = state as? TransferState.Done
        if (done != null) {
            Text(stringResource(R.string.transfer_received, done.other), style = Type.section)
            ActionButton(stringResource(R.string.transfer_restart), { Transfer.restart(context) }, Modifier.remembersFocus("done", first = true), main = true)
        } else if (!Progress(state, transfer, isReceiving = true)) {
            val waiting = state as? TransferState.Waiting
            if (waiting == null) {
                Text(stringResource(R.string.transfer_receive_about), color = Palette.secondary)
                ActionButton(stringResource(R.string.transfer_receive), transfer::receive, Modifier.remembersFocus("receive", first = true), Icons.download)
            } else {
                Text(stringResource(R.string.transfer_waiting), style = Type.label)
                Text(stringResource(R.string.transfer_waiting_about), color = Palette.secondary)
                waiting.address?.let { Text(stringResource(R.string.transfer_at, it), color = Palette.secondary) }
                ActionButton(stringResource(R.string.cancel), transfer::stop, Modifier.remembersFocus("cancel", first = true))
            }
        }
    } }
}

/** Each step of a transfer takes the remote anew: what it was on has just left the screen. */
@Composable
private fun Stage(state: TransferState, content: @Composable () -> Unit) = key(state::class) {
    CompositionLocalProvider(LocalFocusMemory provides remember { mutableStateOf(null) }, content)
}

/** What both sides show the same. False when the page has something else to show. */
@Composable
private fun Progress(state: TransferState, transfer: Transfer, isReceiving: Boolean): Boolean {
    when (state) {
        is TransferState.Checking -> {
            Text(stringResource(R.string.transfer_check, state.other), color = Palette.secondary)
            Text(state.code.chunked(3).joinToString(" "), style = Type.hero)
            if (isReceiving) Text(stringResource(R.string.transfer_replaces), color = Palette.secondary)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(R.string.transfer_same), { transfer.answer(true) }, Modifier.remembersFocus("same", first = true), main = true)
                ActionButton(stringResource(R.string.transfer_different), { transfer.stop() })
            }
        }
        TransferState.Connecting -> Text(stringResource(R.string.online_connecting), style = Type.label)
        is TransferState.Moving -> { Text(stringResource(R.string.transfer_moving, state.other), style = Type.label); ActionButton(stringResource(R.string.cancel), transfer::stop, Modifier.remembersFocus("stop", first = true)) }
        is TransferState.Failed -> { Text(explain(state.error), color = Palette.progress); return false }
        else -> return false
    }
    return true
}
