// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.alerts

import android.app.NotificationManager
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.dayName
import com.ari1008.tribune.recording.rememberNotificationAsk
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Switch
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.underBar

/** Which alerts to send, and what they are about to say. */
@Composable
fun AlertsPage(app: TribuneApp, navigator: Navigator) {
    val state by app.alerts.state.collectAsStateWithLifecycle()
    val forTeams by app.scores.forTeams.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val manager = remember { context.getSystemService(NotificationManager::class.java) }
    var isAllowed by remember { mutableStateOf(manager.areNotificationsEnabled()) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { isAllowed = manager.areNotificationsEnabled() }
    val ask = rememberNotificationAsk()
    LaunchedEffect(Unit) { ask(); app.alerts.refresh() }
    Column(Modifier.fillMaxSize().underBar()) {
        PageHeader(stringResource(R.string.alerts), navigator::back)
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = LocalMetrics.current.margin, vertical = 14.dp).widthIn(max = 620.dp), Arrangement.spacedBy(12.dp)) {
            if (!isAllowed) {
                Text(stringResource(R.string.alerts_off))
                ActionButton(stringResource(R.string.alerts_open_settings), {
                    val intent = if (android.os.Build.VERSION.SDK_INT >= 26) Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
                    runCatching { context.startActivity(intent) }
                }, main = true)
            }
            Switch(stringResource(R.string.alerts_matches), stringResource(R.string.alerts_matches_about), state.matches, onChange = app.alerts::wantMatches)
            Switch(stringResource(R.string.alerts_scores), stringResource(R.string.alerts_scores_about), forTeams, onChange = app.scores::wantTeams)
            Switch(stringResource(R.string.alerts_releases), stringResource(R.string.alerts_releases_about), state.releases, onChange = app.alerts::wantReleases)
            if (state.isPlanning && state.coming.isEmpty()) Text(stringResource(R.string.alerts_looking), color = Palette.secondary)
            if (state.coming.isNotEmpty()) {
                Text(stringResource(R.string.alerts_next), Modifier.padding(top = 10.dp), style = Type.section)
                state.coming.forEach { Line(it.title, "${dayName(it.at + SportAlerts.LEAD)} · ${it.text}") }
            }
            if (state.soon.isNotEmpty()) {
                Text(stringResource(R.string.alerts_soon), Modifier.padding(top = 10.dp), style = Type.section)
                state.soon.forEach { release -> Line(app.alerts.name(release), release.day?.let(app.alerts::longDay) ?: stringResource(R.string.release_announced)) }
            }
        }
    }
}

@Composable
private fun Line(title: String, about: String) {
    Column(Modifier.padding(vertical = 2.dp), Arrangement.spacedBy(2.dp)) {
        Text(title, style = Type.label)
        Text(about, color = Palette.secondary, style = Type.small)
    }
}
