// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.music

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.annotation.OptIn
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSourceBitmapLoader
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.session.CacheBitmapLoader
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.ari1008.tribune.MainActivity
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp

/** Keeps the music going with the screen off, with its controls in the notification, on the lock screen and on a headset. The work itself is [MusicPlayer]'s. */
@OptIn(UnstableApi::class)
class MusicService : MediaSessionService() {
    private var session: MediaSession? = null
    private val app get() = application as TribuneApp

    override fun onCreate() {
        super.onCreate()
        val player = app.music.player ?: return stopSelf()
        setMediaNotificationProvider(DefaultMediaNotificationProvider.Builder(this).setNotificationId(NOTIFICATION).setChannelId("music").setChannelName(R.string.music).build())
        val open = PendingIntent.getActivity(this, NOTIFICATION, Intent(this, MainActivity::class.java).setAction(MainActivity.OPEN_MUSIC), PendingIntent.FLAG_IMMUTABLE)
        // Through the app's own network: a Plex cover has no other way in.
        val covers = DataSourceBitmapLoader.Builder(this).setDataSourceFactory(DefaultDataSource.Factory(this, OkHttpDataSource.Factory { app.http.newCall(it) })).build()
        session = MediaSession.Builder(this, player).setId("tribune-music").setSessionActivity(open).setBitmapLoader(CacheBitmapLoader(covers)).build().also(::addSession)
        running = this
    }

    override fun onGetSession(controller: MediaSession.ControllerInfo): MediaSession? = session?.takeIf { controller.packageName == packageName || controller.isTrusted }

    /** Swiped away from the recent apps, it goes on if it plays. */
    override fun onTaskRemoved(rootIntent: Intent?) { if (!app.music.isPlaying) app.music.stop() }

    override fun onDestroy() {
        running = null
        session?.release()
        session = null
        super.onDestroy()
    }

    companion object {
        private const val NOTIFICATION = 1002
        private var running: MusicService? = null

        /** Another player has taken over: the notification and the headset speak to it from now on. */
        fun follow(player: Player) { running?.session?.player = player }

        fun follow(context: Context, isActive: Boolean) {
            val service = Intent(context, MusicService::class.java)
            if (isActive) runCatching { context.startService(service) } else context.stopService(service)
        }
    }
}
