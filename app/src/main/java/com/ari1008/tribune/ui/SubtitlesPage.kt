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
import com.ari1008.tribune.subtitles.SubtitleError
import com.ari1008.tribune.subtitles.SubtitleService
import kotlinx.coroutines.launch

/** The person's own accounts with the subtitle services. What they type is checked by the service, then kept encrypted. */
@Composable
fun SubtitlesPage(app: TribuneApp, navigator: Navigator) {
    val logins by app.subtitles.logins.collectAsStateWithLifecycle()
    var typing by remember { mutableStateOf<SubtitleService?>(null) }
    PageScroll {
        Column(Modifier.fillMaxSize().underBar().imePadding().verticalScroll(rememberScrollState()).padding(vertical = 12.dp), Arrangement.spacedBy(14.dp)) {
            PageHeader(stringResource(R.string.online_services), navigator::back)
            Column(Modifier.padding(horizontal = LocalMetrics.current.margin).widthIn(max = 620.dp), Arrangement.spacedBy(10.dp)) {
                Text(stringResource(R.string.online_about), color = Palette.secondary)
                for (service in SubtitleService.entries) {
                    Text(service.title, Modifier.padding(top = 16.dp), style = Type.section)
                    when {
                        service.keyPage == null -> Text(stringResource(R.string.online_no_account), color = Palette.secondary)
                        service in logins -> {
                            Text(stringResource(R.string.online_connected), style = Type.label)
                            ActionButton(stringResource(R.string.online_disconnect), { app.subtitles.disconnect(service) }, Modifier.remembersFocus(service.name))
                        }
                        typing == service -> Form(app, service) { typing = null }
                        else -> ActionButton(stringResource(R.string.online_connect), { typing = service }, Modifier.remembersFocus(service.name))
                    }
                }
            }
        }
    }
}

@Composable
private fun Form(app: TribuneApp, service: SubtitleService, onDone: () -> Unit) {
    var key by remember { mutableStateOf("") }
    var name by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<SubtitleError?>(null) }
    val scope = rememberCoroutineScope()
    val browser = LocalUriHandler.current
    val signsIn = service == SubtitleService.OPENSUBTITLES
    val ready = !busy && key.isNotBlank() && (!signsIn || name.isNotBlank() && password.isNotEmpty())
    fun connect() {
        if (!ready) return
        busy = true; error = null
        scope.launch {
            try { app.subtitles.connect(service, key, name, password); onDone() } catch (e: SubtitleError) { error = e } finally { busy = false }
        }
    }
    val page = service.keyPage.orEmpty()
    Text(stringResource(R.string.online_key_page, page.removePrefix("https://")), color = Palette.secondary)
    if (!LocalMetrics.current.isTv) ActionButton(stringResource(R.string.online_key_open), { runCatching { browser.openUri(page) } })
    Field(key, { key = it }, stringResource(R.string.online_key), KeyboardType.Password, last = !signsIn, onDone = ::connect)
    if (signsIn) {
        Field(name, { name = it }, stringResource(R.string.field_username), KeyboardType.Text)
        Field(password, { password = it }, stringResource(R.string.field_password), KeyboardType.Password, last = true, onDone = ::connect)
    }
    error?.let { Text(explain(it), color = Palette.progress) }
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        ActionButton(stringResource(R.string.cancel), onDone)
        ActionButton(stringResource(if (busy) R.string.online_connecting else R.string.online_connect), ::connect, main = true, enabled = ready)
    }
}
