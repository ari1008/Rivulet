// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.tracking

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.remembersFocus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The services what is watched goes to, the question at the end, and the file for Letterboxd. */
@Composable
fun TrackingPage(app: TribuneApp, navigator: Navigator) {
    val hub = app.tracking
    val state by hub.state.collectAsStateWithLifecycle()
    val isTv = LocalMetrics.current.isTv
    FormPage(stringResource(R.string.tracking), navigator) {
        Text(stringResource(R.string.tracking_about), color = Palette.secondary)
        for (service in TrackingService.entries) {
            Text(service.title, Modifier.padding(top = 16.dp), style = Type.section)
            val first = Modifier.remembersFocus(service.name, first = service == TrackingService.TRAKT)
            if (service in state.clients && service !in state.expired) {
                Text(stringResource(R.string.online_connected), style = Type.label)
                if (!service.hasLikes) Text(stringResource(R.string.tracking_no_likes, service.title), color = Palette.secondary)
                ActionButton(stringResource(R.string.online_disconnect), { hub.disconnect(service) }, first)
            } else {
                if (service in state.expired) Text(stringResource(R.string.tracking_signed_out), color = Palette.progress)
                Connect(hub, service, state.clients[service].orEmpty(), first)
            }
        }
        // Trakt's terms ask for this sentence.
        Text(stringResource(R.string.tracking_trakt_notice), Modifier.padding(top = 8.dp), Palette.secondary, style = Type.small)
        SheetLine(stringResource(R.string.tracking_ask), Icons.star, Modifier.padding(top = 8.dp), isOn = state.asksForRating) { hub.ask(!state.asksForRating) }
        Text(stringResource(R.string.tracking_ask_about), color = Palette.secondary, style = Type.small)
        if (!isTv) Letterboxd(state)
    }
}

@Composable
private fun Letterboxd(state: TrackingHub.State) {
    val context = LocalContext.current
    val browser = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/csv")) { place ->
        if (place != null) scope.launch(Dispatchers.IO) { runCatching { context.contentResolver.openOutputStream(place)?.use { it.write(TrackingHub.letterboxd(state).toByteArray()) } } }
    }
    Text("Letterboxd", Modifier.padding(top = 16.dp), style = Type.section)
    Text(stringResource(R.string.letterboxd_about), color = Palette.secondary)
    if (state.watched.isEmpty()) Text(stringResource(R.string.letterboxd_none), color = Palette.secondary)
    else ActionButton(stringResource(R.string.letterboxd_export), { runCatching { save.launch("Letterboxd.csv") } }, icon = Icons.download)
    ActionButton(stringResource(R.string.letterboxd_open), { runCatching { browser.openUri("https://letterboxd.com/import/") } })
}

/** The client ID of the person's own app registration, then a code approved on the service's site. */
@Composable
private fun Connect(hub: TrackingHub, service: TrackingService, known: String, spot: Modifier) {
    var open by remember { mutableStateOf(false) }
    var typed by remember { mutableStateOf(known) }
    var code by remember { mutableStateOf<DeviceCode?>(null) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var work by remember { mutableStateOf<Job?>(null) }
    val scope = rememberCoroutineScope()
    val browser = LocalUriHandler.current
    val isTv = LocalMetrics.current.isTv
    fun connect() {
        if (work != null || TrackingClient.cleaned(typed).isEmpty()) return
        error = null
        work = scope.launch {
            try {
                val client = hub.client(service, typed)
                val given = client.deviceCode()
                code = given
                hub.connect(service, client.clientId, client.tokens(given))
            } catch (e: CancellationException) { throw e } catch (e: ServiceError) { error = e } finally { code = null; work = null }
        }
    }
    val given = code
    when {
        given != null -> {
            Text(stringResource(R.string.tracking_type_code, given.page.removePrefix("https://")), color = Palette.secondary)
            Text(given.typed, style = Type.hero)
            Text(stringResource(R.string.tracking_waiting, service.title), color = Palette.secondary)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (!isTv) ActionButton(stringResource(R.string.tracking_open, service.title), { runCatching { browser.openUri(given.page) } }, main = true)
                ActionButton(stringResource(R.string.cancel), { work?.cancel() }, spot)
            }
        }
        !open -> ActionButton(stringResource(R.string.online_connect), { open = true }, spot)
        else -> {
            for (step in if (service == TrackingService.TRAKT) TRAKT_STEPS else SIMKL_STEPS) Text(stringResource(step), color = Palette.secondary)
            if (isTv) Text(service.register.removePrefix("https://"), style = Type.label) else ActionButton(stringResource(R.string.tracking_create, service.title), { runCatching { browser.openUri(service.register) } })
            error?.let { Text(explain(it), color = Palette.progress) }
            Field(typed, { typed = it }, stringResource(R.string.tracking_client_id), KeyboardType.Ascii, last = true, onDone = ::connect)
            Text(stringResource(R.string.tracking_client_about), color = Palette.secondary, style = Type.small)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(R.string.cancel), { work?.cancel(); open = false }, spot)
                ActionButton(stringResource(if (work != null) R.string.online_connecting else R.string.online_connect), ::connect, main = true, enabled = work == null && typed.isNotBlank())
            }
        }
    }
}
private val TRAKT_STEPS = listOf(R.string.tracking_trakt_1, R.string.tracking_trakt_2, R.string.tracking_step_3)
private val SIMKL_STEPS = listOf(R.string.tracking_simkl_1, R.string.tracking_simkl_2, R.string.tracking_step_3)

/** Five stars and a like, sent to every connected service on Done. */
@Composable
fun RatingSheet(hub: TrackingHub, title: Tracked, onClose: () -> Unit) {
    var opinion by remember { mutableStateOf(hub.state.value.opinion(title)) }
    // Kept as half stars, so a score given elsewhere rounds up to the star it is in.
    val stars = ((opinion.score ?: 0) + 1) / 2
    SheetFrame(title.name, stringResource(R.string.rating_question), onClose) { focus ->
        Row(Modifier.fillMaxWidth().padding(vertical = 14.dp), Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally)) {
            for (star in 1..5) RoundButton(
                if (star <= stars) Icons.star else Icons.starOutline, stringResource(R.string.rating_stars, star),
                // The star already set clears it.
                { opinion = opinion.copy(score = if (stars == star) null else star * 2) }, if (star == 3) Modifier.focusRequester(focus) else Modifier, size = 52.dp,
            )
        }
        SheetLine(stringResource(R.string.rating_like), Icons.heart, isOn = opinion.liked) { opinion = opinion.copy(liked = !opinion.liked) }
        Row(Modifier.padding(top = 12.dp), Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(R.string.rating_later), onClose)
            ActionButton(stringResource(R.string.rating_done), { hub.setOpinion(opinion, title); onClose() }, main = true)
        }
    }
}
