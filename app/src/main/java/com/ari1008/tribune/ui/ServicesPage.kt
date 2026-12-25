// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.services.KeyedService
import com.ari1008.tribune.services.ServiceError
import kotlinx.coroutines.launch

/** A page of forms: a heading, then lines no wider than reads well. */
@Composable
fun FormPage(title: String, navigator: Navigator, content: @Composable () -> Unit) = PageScroll {
    Column(Modifier.fillMaxSize().openedPage().imePadding().verticalScroll(rememberScrollState()).padding(vertical = 12.dp), Arrangement.spacedBy(14.dp)) {
        PageHeader(title, navigator::back)
        Column(Modifier.padding(horizontal = LocalMetrics.current.margin).widthIn(max = 620.dp), Arrangement.spacedBy(10.dp)) { content() }
    }
}

/** The person's own accounts with the services that know more of titles than a server does. */
@Composable
fun ServicesPage(app: TribuneApp, navigator: Navigator) {
    val keys by app.keys.keys.collectAsStateWithLifecycle()
    val seerr by app.requests.account.collectAsStateWithLifecycle()
    var typing by remember { mutableStateOf<KeyedService?>(null) }
    FormPage(stringResource(R.string.services), navigator) {
        for (service in KeyedService.entries) {
            Text(service.title, Modifier.padding(top = 16.dp), style = Type.section)
            Text(stringResource(if (service == KeyedService.MDBLIST) R.string.services_mdblist else R.string.services_tmdb), color = Palette.secondary)
            when {
                service in keys -> {
                    Text(stringResource(R.string.online_connected), style = Type.label)
                    ActionButton(stringResource(R.string.online_disconnect), { app.keys.disconnect(service); if (service == KeyedService.TMDB) app.catalog.keyChanged() }, Modifier.remembersFocus(service.name, first = service == KeyedService.MDBLIST))
                }
                typing == service -> KeyForm(app, service) { typing = null }
                else -> ActionButton(stringResource(R.string.online_connect), { typing = service }, Modifier.remembersFocus(service.name, first = service == KeyedService.MDBLIST))
            }
        }
        Text("Seerr", Modifier.padding(top = 16.dp), style = Type.section)
        Text(stringResource(R.string.seerr_about), color = Palette.secondary)
        seerr?.let { Text(stringResource(R.string.seerr_connected, it.serverName, it.userName), style = Type.label) }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (seerr == null) ActionButton(stringResource(R.string.online_connect), { navigator.open(Page.SeerrAccount) }, Modifier.remembersFocus("seerr"))
            else {
                ActionButton(stringResource(R.string.requests_open), { navigator.open(Page.Requests()) }, Modifier.remembersFocus("seerr"))
                ActionButton(stringResource(R.string.online_disconnect), app.requests::signOut)
            }
        }
        Text(stringResource(R.string.services_tmdb_notice), Modifier.padding(top = 16.dp), Palette.secondary, style = Type.small)
    }
}

@Composable
private fun KeyForm(app: TribuneApp, service: KeyedService, onDone: () -> Unit) {
    var key by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    val scope = rememberCoroutineScope()
    val browser = LocalUriHandler.current
    fun connect() {
        if (busy || key.isBlank()) return
        busy = true; error = null
        scope.launch {
            try { app.keys.connect(service, key); if (service == KeyedService.TMDB) app.catalog.keyChanged(); onDone() } catch (e: ServiceError) { error = e } finally { busy = false }
        }
    }
    Text(stringResource(R.string.online_key_page, service.page.removePrefix("https://")), color = Palette.secondary)
    if (!LocalMetrics.current.isTv) ActionButton(stringResource(R.string.online_key_open), { runCatching { browser.openUri(service.page) } })
    Field(key, { key = it }, stringResource(R.string.online_key), KeyboardType.Password, last = true, onDone = ::connect)
    error?.let { Text(explain(it), color = Palette.progress) }
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        ActionButton(stringResource(R.string.cancel), onDone)
        ActionButton(stringResource(if (busy) R.string.online_connecting else R.string.online_connect), ::connect, main = true, enabled = !busy && key.isNotBlank())
    }
}
