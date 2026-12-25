// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.downloads

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.ari1008.tribune.MainActivity
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** Keeps the app alive while files come in, with the notification Android asks for. The work itself is [DownloadCenter]'s. */
class DownloadService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var following = false
    private val center get() = (application as TribuneApp).downloads

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val type = if (Build.VERSION.SDK_INT >= 29) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
        try { ServiceCompat.startForeground(this, ID, notification(null, 0f), type) } catch (_: IllegalStateException) { stopSelf(); return START_NOT_STICKY }
        if (following) return START_NOT_STICKY
        following = true
        val manager = getSystemService(NotificationManager::class.java)
        scope.launch {
            combine(center.all, (application as TribuneApp).adults.shield) { all, shield ->
                val current = all.firstOrNull { it.state == DownloadState.RUNNING || it.state == DownloadState.PREPARING } ?: all.firstOrNull { !it.isOver }
                // The name of a hidden title must not show on the lock screen either.
                current?.takeIf { !it.isHidden(shield) }?.title?.let { listOfNotNull(it.seriesName, it.name).joinToString(" · ") } to ((current?.overall ?: 0f) * 100).toInt()
            }.distinctUntilChanged().collect { (name, percent) -> manager.notify(ID, notification(name, percent / 100f)) }
        }
        scope.launch { center.isBusy.first { !it }; stopSelf() }
        return START_NOT_STICKY
    }

    /** Android 15 stops this kind of work after six hours in a day: the rest waits for its turn. */
    override fun onTimeout(startId: Int, fgsType: Int) { center.stop(); stopSelf() }

    override fun onDestroy() { scope.cancel() }

    private fun notification(name: String?, progress: Float): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        if (Build.VERSION.SDK_INT >= 26) getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, getString(R.string.downloads), NotificationManager.IMPORTANCE_LOW))
        return NotificationCompat.Builder(this, CHANNEL).setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(getString(R.string.downloading)).setContentText(name).setContentIntent(open)
            .setProgress(100, (progress * 100).toInt(), progress <= 0f).setOngoing(true).setOnlyAlertOnce(true).setSilent(true).build()
    }

    companion object {
        private const val ID = 1
        private const val CHANNEL = "downloads"

        /** Refused by Android while the app is out of sight: the work then lasts as long as what woke it. */
        fun start(context: Context) {
            try { ContextCompat.startForegroundService(context, Intent(context, DownloadService::class.java)) } catch (_: IllegalStateException) { }
        }
    }
}

/** Wakes the downloads once the device has a network they may use, a few minutes at a time, even with the app closed. */
class WaitingJob : JobService() {
    private var watch: Job? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val app = application as TribuneApp
        app.downloads.wake()
        watch = app.background.launch(Dispatchers.Main) { app.downloads.isBusy.first { !it }; jobFinished(params, false) }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean { watch?.cancel(); return true }

    companion object {
        private const val ID = 1
        private fun scheduler(context: Context) = context.getSystemService(JobScheduler::class.java)

        fun schedule(context: Context, overMobile: Boolean, soon: Boolean) {
            val job = JobInfo.Builder(ID, ComponentName(context, WaitingJob::class.java))
                .setRequiredNetworkType(if (overMobile) JobInfo.NETWORK_TYPE_ANY else JobInfo.NETWORK_TYPE_UNMETERED)
                .setMinimumLatency(if (soon) 0 else 15 * 60_000L).build()
            scheduler(context).schedule(job)
        }

        fun cancel(context: Context) = scheduler(context).cancel(ID)
    }
}
