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
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type
import androidx.compose.ui.text.style.TextAlign
import com.ari1008.tribune.live.LiveState
import com.ari1008.tribune.live.hour
import com.ari1008.tribune.live.rememberNow

/** A recording that would lose the subscription's stream if something else were opened now. */
class LineRisk(val title: String?, val until: Long, val here: Recording?, val server: ServerRecording?) {
    val key: Any? get() = here?.id ?: server?.id
}

/** [channel] is what is about to play: the one this device records is watched from its file, and takes nothing. */
fun lineRisk(live: LiveState, own: List<Recording>, server: List<ServerRecording>, accepted: Set<Int>, channel: String?, now: Long): LineRisk? {
    val allowed = live.source?.connections ?: return null
    val here = own.filter { it.takesLine }
    val there = server.filter { it.isOn(now) && it.id !in accepted }
    if (here.any { it.isRunning && it.channel.id == channel } || here.size + there.size < allowed) return null
    here.firstOrNull()?.let { return LineRisk(it.title, it.until, it, null) }
    return there.firstOrNull()?.let { LineRisk(it.title.ifEmpty { it.channelName }, it.end, null, it) }
}

@Composable
fun rememberLineRisk(app: TribuneApp, channel: String?): LineRisk? {
    val live by app.live.state.collectAsStateWithLifecycle()
    val own by app.recordings.all.collectAsStateWithLifecycle()
    val server by app.dispatcharr.state.collectAsStateWithLifecycle()
    val shield by app.adults.shield.collectAsStateWithLifecycle()
    val now by rememberNow()
    LaunchedEffect(Unit) { app.dispatcharr.refresh(force = false) }
    val risk = lineRisk(live, own, server.recordings, app.dispatcharr.accepted, channel, now)
    return if (risk?.here?.channel?.isHidden(shield) == true) LineRisk(null, risk.until, risk.here, null) else risk
}

/** Asked before anything takes the stream of a recording, and shown in place of what was playing when one starts. */
@Composable
fun LineQuestion(app: TribuneApp, risk: LineRisk, onBack: () -> Unit) {
    val back = remember { FocusRequester() }
    LaunchedEffect(risk.key) { runCatching { back.requestFocus() } }
    Column(Modifier.fillMaxSize().background(Palette.background).padding(32.dp), Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Text(stringResource(R.string.recording_now), style = Type.page)
        Text(stringResource(R.string.recording_risk, risk.title ?: stringResource(R.string.recording), hour(risk.until)), Modifier.widthIn(max = 520.dp), Palette.secondary, textAlign = TextAlign.Center)
        ActionButton(stringResource(R.string.recording_leave), onBack, Modifier.focusRequester(back), main = true)
        ActionButton(stringResource(if (risk.here != null) R.string.recording_stop_watch else R.string.recording_watch_anyway), {
            risk.here?.let { app.recordings.stop(it.id) }
            risk.server?.let { app.dispatcharr.accept(it.id) }
        })
    }
}

/** For what plays from the subscription and is not a channel of the live page. */
@Composable
fun LineGuard(app: TribuneApp, onBack: () -> Unit, content: @Composable () -> Unit) {
    val risk = rememberLineRisk(app, null)
    if (risk != null) LineQuestion(app, risk, onBack) else content()
}
