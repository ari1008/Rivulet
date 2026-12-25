// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.os.PowerManager
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.ari1008.tribune.MainActivity
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp

/** Keeps the app alive while the TV plays, with the controls in the notification and on the lock screen. The work itself is [CastController]'s. */
@OptIn(UnstableApi::class)
class CastService : MediaSessionService() {
    private var session: MediaSession? = null
    /** A channel passes through this device, and the server hears from it where a film is: both stop if it sleeps. */
    private val awake by lazy { (getSystemService(Context.POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "tribune:cast") }
    @Suppress("DEPRECATION") // The one that replaces it only holds while the screen is on.
    private val radio by lazy {
        (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager).createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "tribune:cast")
    }

    override fun onCreate() {
        super.onCreate()
        setMediaNotificationProvider(DefaultMediaNotificationProvider.Builder(this).setChannelId("cast").setChannelName(R.string.cast_playing).build())
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        session = MediaSession.Builder(this, CastPlayer((application as TribuneApp).cast)).setId("tribune-cast").setSessionActivity(open).build().also(::addSession)
        runCatching { awake.acquire(LONGEST_MS); radio.acquire() }
    }

    override fun onGetSession(controller: MediaSession.ControllerInfo): MediaSession? = session?.takeIf { controller.packageName == packageName || controller.isTrusted }

    /** Swiped away from the recent apps, it goes on: the TV is still playing. */
    override fun onTaskRemoved(rootIntent: Intent?) = Unit

    override fun onDestroy() {
        runCatching { if (awake.isHeld) awake.release(); if (radio.isHeld) radio.release() }
        session?.release()
        session = null
        (application as TribuneApp).cast.onChange = {}
        super.onDestroy()
    }

    companion object {
        private const val LONGEST_MS = 12 * 3_600_000L

        fun follow(context: Context, isActive: Boolean) {
            val service = Intent(context, CastService::class.java)
            if (isActive) runCatching { context.startService(service) } else context.stopService(service)
        }
    }
}
