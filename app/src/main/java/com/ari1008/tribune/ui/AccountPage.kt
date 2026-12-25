// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.live.LiveTv
import com.ari1008.tribune.live.Reading
import java.text.DateFormat
import java.util.Date

@Composable
fun AccountPage(app: TribuneApp, server: EmbyServer) {
    var asking by remember { mutableStateOf(false) }
    Column(
        Modifier.fillMaxSize().underBar().verticalScroll(rememberScrollState()).padding(horizontal = LocalMetrics.current.margin, vertical = 12.dp).widthIn(max = 620.dp),
        Arrangement.spacedBy(14.dp),
    ) {
        Text(stringResource(R.string.tab_account), style = Type.page)
        Text(stringResource(R.string.signed_in_as, server.account.userName, server.account.serverName), style = Type.label)
        if (asking) {
            Text(stringResource(R.string.sign_out_question))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(R.string.cancel), { asking = false })
                ActionButton(stringResource(R.string.sign_out), app::signOut, main = true)
            }
        } else {
            ActionButton(stringResource(R.string.sign_out), { asking = true })
        }
        LiveSection(app.live)
        Text(stringResource(R.string.version, BuildConfig.VERSION_NAME), Modifier.padding(top = 16.dp), Palette.secondary, style = Type.small)
        Text(stringResource(R.string.about), color = Palette.secondary, style = Type.small)
        Text(stringResource(R.string.open_source), color = Palette.secondary, style = Type.small)
    }
}

/** The live TV subscription. Its address is never shown: it can hold the login. */
@Composable
private fun LiveSection(live: LiveTv) {
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    var asking by remember { mutableStateOf(false) }
    val source = state.source ?: return
    Text(stringResource(R.string.tab_live), Modifier.padding(top = 16.dp), style = Type.section)
    val until = source.expiresAt?.let { stringResource(R.string.live_expires, DateFormat.getDateInstance(DateFormat.LONG).format(Date(it))) }
    Text(listOfNotNull(stringResource(R.string.live_count, state.channels.size), until).joinToString(" · "), style = Type.label)
    if (asking) {
        Text(stringResource(R.string.live_remove_question))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(R.string.cancel), { asking = false })
            ActionButton(stringResource(R.string.live_remove), { asking = false; live.disconnect() }, main = true)
        }
    } else Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        ActionButton(stringResource(if (state.reading == Reading.NOTHING) R.string.live_refresh else R.string.live_refreshing), live::refresh, enabled = state.reading == Reading.NOTHING)
        ActionButton(stringResource(R.string.live_remove), { asking = true })
    }
}
