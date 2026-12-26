// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.os.Build
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.R
import com.ari1008.tribune.music.Crossfade
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.alerts.isTv
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.live.Reading
import com.ari1008.tribune.people.Access
import com.ari1008.tribune.people.ViewerBadge
import com.ari1008.tribune.widgets.ArrivalsWidget
import com.ari1008.tribune.widgets.TeamsWidget
import com.ari1008.tribune.widgets.ToWatchWidget
import java.text.DateFormat
import java.util.Date

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun AccountPage(app: TribuneApp, server: MediaServer, access: Access, navigator: Navigator) {
    Column(
        Modifier.fillMaxSize().underBar().verticalScroll(rememberScrollState()).padding(horizontal = LocalMetrics.current.margin, vertical = 12.dp).widthIn(max = 620.dp),
        Arrangement.spacedBy(14.dp),
    ) {
        Text(stringResource(R.string.tab_account), style = Type.page)
        val people = access.people
        people.active?.let { me ->
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) { ViewerBadge(me, 44.dp); Text(me.name, style = Type.section) }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(R.string.people_change), app.people::offer, Modifier.remembersFocus("who"), Icons.person)
                if (!access.isManager && !access.isChild) ActionButton(stringResource(R.string.people_mine), { navigator.open(Page.PersonSettings(me.id)) }, Modifier.remembersFocus("mine"), Icons.lock)
            }
        }
        if (access.isManager) {
            val home by app.manager.state.collectAsStateWithLifecycle()
            LaunchedEffect(Unit) { app.manager.look() }
            if (home.isOffered) {
                Text(stringResource(R.string.manage), Modifier.padding(top = 4.dp), style = Type.section)
                Text(stringResource(R.string.manage_about), color = Palette.secondary)
                ActionButton(stringResource(R.string.manage_open), { navigator.open(Page.Manage) }, Modifier.remembersFocus("manage"), Icons.shield)
            }
            for (one in server.parts) SignedInServer(app, server, one)
            Text(stringResource(R.string.server_add_about), color = Palette.secondary)
            ActionButton(stringResource(R.string.server_add), { navigator.open(Page.AddServer) }, Modifier.remembersFocus("addServer"), Icons.plus)
            Text(stringResource(R.string.people), Modifier.padding(top = 16.dp), style = Type.section)
            Text(stringResource(R.string.people_about), color = Palette.secondary)
            ActionButton(stringResource(if (people.isShared) R.string.people_manage else R.string.people_add), { navigator.open(Page.People) }, Modifier.remembersFocus("people"), Icons.person)
        }
        if (!LocalMetrics.current.isTv) {
            Text(stringResource(R.string.downloads), Modifier.padding(top = 16.dp), style = Type.section)
            Text(stringResource(R.string.downloads_about), color = Palette.secondary)
            ActionButton(stringResource(R.string.downloads_open), { navigator.open(Page.Downloads) }, Modifier.remembersFocus("downloads"), Icons.download)
        }
        if (!access.isChild) {
            LiveSection(app, access, navigator)
            FilmsSection(app, access, navigator)
            MusicSection(app)
        }
        if (access.isManager) {
            Text(stringResource(R.string.subtitles), Modifier.padding(top = 16.dp), style = Type.section)
            Text(stringResource(R.string.online_about), color = Palette.secondary)
            ActionButton(stringResource(R.string.online_services), { navigator.open(Page.Subtitles) }, Modifier.remembersFocus("subtitles"), Icons.subtitles)
            Text(stringResource(R.string.services), Modifier.padding(top = 16.dp), style = Type.section)
            Text(stringResource(R.string.services_about), color = Palette.secondary)
            ActionButton(stringResource(R.string.services_open), { navigator.open(Page.Services) }, Modifier.remembersFocus("services"), Icons.star)
        } else if (!access.isChild) {
            val seerr by app.requests.account.collectAsStateWithLifecycle()
            Text(stringResource(R.string.requests), Modifier.padding(top = 16.dp), style = Type.section)
            Text(seerr?.let { stringResource(R.string.seerr_connected, it.serverName, it.userName) } ?: stringResource(R.string.seerr_yours), color = Palette.secondary)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(if (seerr == null) R.string.online_connect else R.string.requests_open), { navigator.open(if (seerr == null) Page.SeerrAccount else Page.Requests()) }, Modifier.remembersFocus("requests"), Icons.plus)
                if (seerr != null) ActionButton(stringResource(R.string.online_disconnect), app.requests::signOut)
            }
        }
        if (!access.isChild) {
            Text(stringResource(R.string.tracking), Modifier.padding(top = 16.dp), style = Type.section)
            Text(stringResource(R.string.tracking_about), color = Palette.secondary)
            ActionButton(stringResource(R.string.tracking_open_page), { navigator.open(Page.Tracking) }, Modifier.remembersFocus("tracking"), Icons.eye)
        }
        if (access.isManager) {
            Text(stringResource(R.string.transfer), Modifier.padding(top = 16.dp), style = Type.section)
            Text(stringResource(R.string.transfer_about), color = Palette.secondary)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(R.string.transfer_send_short), { navigator.open(Page.SendSettings) }, Modifier.remembersFocus("send"))
                ActionButton(stringResource(R.string.transfer_receive_short), { navigator.open(Page.ReceiveSettings) }, Modifier.remembersFocus("receive"))
            }
        }
        WidgetButtons()
        Text(stringResource(R.string.version, BuildConfig.VERSION_NAME), Modifier.padding(top = 16.dp), Palette.secondary, style = Type.small)
        Text(stringResource(R.string.about), color = Palette.secondary, style = Type.small)
        Text(stringResource(R.string.open_source), color = Palette.secondary, style = Type.small)
    }
}

@Composable
private fun MusicSection(app: TribuneApp) {
    Text(stringResource(R.string.music), Modifier.padding(top = 16.dp), style = Type.section)
    Switch(stringResource(R.string.music_level), stringResource(R.string.music_level_about), app.music.isLevelled, onChange = app.music::level)
    Text(stringResource(R.string.music_fade), style = Type.label)
    Text(stringResource(R.string.music_fade_about), color = Palette.secondary, style = Type.small)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (seconds in Crossfade.CHOICES) Chip(if (seconds == 0) stringResource(R.string.music_fade_off) else stringResource(R.string.music_fade_seconds, seconds), app.music.fadeSeconds == seconds, { app.music.fade(seconds) }, Modifier.remembersFocus("fade$seconds"))
    }
}

/** One of the servers, and the way out of it. */
@Composable
private fun SignedInServer(app: TribuneApp, all: MediaServer, server: MediaServer) = key(server.owner) {
    var asking by remember { mutableStateOf(false) }
    Text(stringResource(R.string.signed_in_as, server.account.userName, all.label(server)), style = Type.label)
    val spot = Modifier.remembersFocus("signOut:${server.owner}")
    // The question takes the remote from the button it replaces, by its name: with nothing focused, it would leap to the top of the page.
    if (asking) {
        Text(stringResource(R.string.sign_out_question))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(R.string.cancel), { asking = false }, spot)
            ActionButton(stringResource(R.string.sign_out), { app.signOut(server) }, main = true)
        }
    } else ActionButton(stringResource(R.string.sign_out), { asking = true }, spot)
}

/** The subscription's films and series, and the lock on its pornography. */
@Composable
private fun FilmsSection(app: TribuneApp, access: Access, navigator: Navigator) {
    val live by app.live.state.collectAsStateWithLifecycle()
    val films by app.films.state.collectAsStateWithLifecycle()
    val locks by app.adults.locksSomething.collectAsStateWithLifecycle()
    if (live.source == null) return
    LaunchedEffect(Unit) { app.films.read() }
    if (live.source?.isXtream == true && access.ownsLive) {
        Text(stringResource(R.string.iptv_section), Modifier.padding(top = 16.dp), style = Type.section)
        Text(
            when {
                !films.isOn -> stringResource(R.string.iptv_hidden)
                films.isEmpty && films.isReading -> stringResource(R.string.iptv_reading)
                films.isEmpty && films.error != null -> stringResource(R.string.iptv_failed)
                films.isEmpty -> stringResource(R.string.iptv_none)
                else -> stringResource(R.string.iptv_count, films.films, films.series)
            }, style = Type.label,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(if (films.isOn) R.string.iptv_hide else R.string.iptv_show), { app.films.show(!films.isOn) })
            if (films.isOn) ActionButton(stringResource(if (films.isReading) R.string.live_refreshing else R.string.iptv_refresh), { app.films.read(force = true) }, enabled = !films.isReading)
        }
    }
    if (locks) {
        Text(stringResource(R.string.adult), Modifier.padding(top = 16.dp), style = Type.section)
        Text(stringResource(R.string.adult_about), color = Palette.secondary)
        ActionButton(stringResource(R.string.adult_manage), { navigator.open(Page.Adults) }, Modifier.remembersFocus("adults"), Icons.lock)
    }
}

/** The live TV subscription. Its address is never shown: it can hold the login. */
@Composable
private fun LiveSection(app: TribuneApp, access: Access, navigator: Navigator) {
    if (!access.hasLive) {
        Text(stringResource(R.string.tab_live), Modifier.padding(top = 16.dp), style = Type.section)
        Text(stringResource(R.string.live_own_about), color = Palette.secondary)
        return ActionButton(stringResource(R.string.live_own_add), { navigator.open(Page.OwnLive) }, Modifier.remembersFocus("ownLive"), Icons.plus)
    }
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    var asking by remember { mutableStateOf(false) }
    val recordings by app.recordings.all.collectAsStateWithLifecycle()
    val recorder by app.dispatcharr.state.collectAsStateWithLifecycle()
    if (state.source == null && recordings.isEmpty() && recorder.link == null) return
    Text(stringResource(R.string.tab_live), Modifier.padding(top = 16.dp), style = Type.section)
    ActionButton(stringResource(R.string.recordings), { navigator.open(Page.Recordings) }, Modifier.remembersFocus("recordings"), Icons.record)
    val source = state.source ?: return
    val locked by app.folderLock.state.collectAsStateWithLifecycle()
    if (access.ownsLive) ActionButton(stringResource(R.string.live_settings), { navigator.open(Page.LiveSettings) }, Modifier.remembersFocus("liveSettings"), Icons.live)
    if (locked.folders.isNotEmpty()) ActionButton(stringResource(R.string.live_locked_folders), { navigator.open(Page.FolderCode()) }, Modifier.remembersFocus("lockedFolders"), Icons.lock)
    val until = source.expiresAt?.let { stringResource(R.string.live_expires, DateFormat.getDateInstance(DateFormat.LONG).format(Date(it))) }
    Text(listOfNotNull(stringResource(R.string.live_count, state.channels.size), until).joinToString(" · "), style = Type.label)
    if (!access.ownsLive) return
    if (asking) {
        Text(stringResource(R.string.live_remove_question))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(R.string.cancel), { asking = false }, Modifier.remembersFocus("removeLive"))
            ActionButton(stringResource(R.string.live_remove), { asking = false; if (access.isManager) { app.downloads.removeAdults(); app.recordings.removeAdults() }; live.disconnect() }, main = true)
        }
    } else Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        ActionButton(stringResource(if (state.reading == Reading.NOTHING) R.string.live_refresh else R.string.live_refreshing), live::refresh, enabled = state.reading == Reading.NOTHING)
        ActionButton(stringResource(R.string.live_remove), { asking = true }, Modifier.remembersFocus("removeLive"))
    }
}

/** Asks the device's home page to take a widget, for those who never look in its list. */
@Composable
private fun WidgetButtons() {
    val context = LocalContext.current
    val manager = remember { if (Build.VERSION.SDK_INT >= 26 && !isTv(context)) AppWidgetManager.getInstance(context)?.takeIf { it.isRequestPinAppWidgetSupported } else null } ?: return
    Text(stringResource(R.string.widgets), Modifier.padding(top = 16.dp), style = Type.section)
    Text(stringResource(R.string.widgets_about), color = Palette.secondary)
    for ((name, widget) in listOf(R.string.widget_to_watch to ToWatchWidget::class.java, R.string.widget_arrivals to ArrivalsWidget::class.java, R.string.widget_teams to TeamsWidget::class.java))
        ActionButton(stringResource(name), { if (Build.VERSION.SDK_INT >= 26) manager.requestPinAppWidget(ComponentName(context, widget), null, null) }, icon = Icons.plus)
}
