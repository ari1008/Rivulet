// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.ari1008.tribune.MainActivity
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.locks.AdultShield
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** Wakes the device on time for the next recording, with the app closed and the screen off. */
object RecordingAlarm {
    fun set(context: Context, at: Long?) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val wake = PendingIntent.getBroadcast(context, 0, Intent(context, RecordingWaker::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        if (at == null) return alarms.cancel(wake)
        // Without the right to be exact, the system may be some minutes late.
        if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, wake)
        else alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, wake)
    }
}

/** The alarm, and what makes the system forget it: a restart, an update of the app, another time of day. */
class RecordingWaker : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = (context.applicationContext as TribuneApp).recordings.arm()
}

/** Keeps the app, the processor and the Wi-Fi awake while something is recorded or copied, and says so. */
class RecordingService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var following = false
    private var awake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null
    private val center get() = (application as TribuneApp).recordings

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Not the kind for transfers: Android 15 ends that one after six hours, and refuses it when the device starts.
        val type = if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0
        try { ServiceCompat.startForeground(this, ID, notification(null, null, false), type) } catch (_: IllegalStateException) { stopSelf(); return START_NOT_STICKY }
        // Killed for its memory, the app comes back and goes on with what is left of the window.
        if (following) return START_STICKY
        following = true
        awake = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "tribune:recording").apply { setReferenceCounted(false); acquire(24 * 3_600_000L) }
        @Suppress("DEPRECATION")
        wifi = (applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager)?.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "tribune:recording")?.apply { setReferenceCounted(false); acquire() }
        val manager = getSystemService(NotificationManager::class.java)
        scope.launch {
            combine(center.all, (application as TribuneApp).adults.shield) { all, shield ->
                val current = all.firstOrNull { it.isRunning } ?: all.firstOrNull { it.state == RecordingState.COPYING }
                Triple(current?.takeIf { !it.channel.isHidden(shield, (application as TribuneApp).folderLock.state.value.hidden) }?.let { "${it.title} · ${it.channel.name}" }, current?.until?.takeIf { current.isRunning }, current?.isRunning == false)
            }.distinctUntilChanged().collect { (name, until, isCopy) -> manager.notify(ID, notification(name, until, isCopy)) }
        }
        scope.launch { center.isBusy.first { !it }; stopSelf() }
        return START_STICKY
    }

    override fun onDestroy() { scope.cancel(); runCatching { awake?.release() }; runCatching { wifi?.release() } }

    private fun notification(name: String?, until: Long?, isCopy: Boolean): Notification {
        val end = until?.let { getString(R.string.recording_until, android.text.format.DateFormat.getTimeFormat(this).format(java.util.Date(it))) }
        return builder(this).setContentTitle(getString(if (isCopy) R.string.recording_copying else R.string.recording_now)).setContentText(listOfNotNull(name, end).joinToString(" · ").ifEmpty { null })
            .setOngoing(true).setOnlyAlertOnce(true).setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE).build()
    }

    companion object {
        private const val ID = 3
        private const val CHANNEL = "recordings"

        private fun builder(context: Context): NotificationCompat.Builder {
            val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
            if (Build.VERSION.SDK_INT >= 26) context.getSystemService(NotificationManager::class.java)
                .createNotificationChannel(NotificationChannel(CHANNEL, context.getString(R.string.recordings), NotificationManager.IMPORTANCE_LOW))
            return NotificationCompat.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_recording).setContentIntent(open).setSilent(true)
        }

        /** Refused by Android while the app is out of sight, but for an alarm: the work then lasts as long as what woke it. */
        fun start(context: Context) {
            try { ContextCompat.startForegroundService(context, Intent(context, RecordingService::class.java)) } catch (_: IllegalStateException) { }
        }

        /** Says how it ended to whoever was not looking. */
        fun tell(context: Context, recording: Recording, shield: AdultShield) {
            if (recording.channel.isHidden(shield, (context.applicationContext as TribuneApp).folderLock.state.value.hidden)) return
            val title = context.getString(if (recording.state == RecordingState.DONE) R.string.recording_done else R.string.recording_failed)
            runCatching { context.getSystemService(NotificationManager::class.java).notify(recording.id.hashCode(), builder(context).setContentTitle(title).setContentText("${recording.title} · ${recording.channel.name}").setAutoCancel(true).build()) }
        }
    }
}
