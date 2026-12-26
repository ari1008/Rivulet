// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.alerts

import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flatMapLatest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.edit
import com.ari1008.tribune.MainActivity
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportJson
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.builtins.ListSerializer
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Date

data class AlertState(
    val matches: Boolean = true, val releases: Boolean = true,
    val coming: List<PlannedAlert> = emptyList(), val soon: List<Release> = emptyList(), val isPlanning: Boolean = false,
)

/**
 * Plans the notifications of matches and releases, and shows them on time with the app closed. Everything is read and
 * decided on the device: there is no server to send anything.
 */
class AlertCenter(private val app: TribuneApp) {
    private val saved = app.getSharedPreferences("alerts", Context.MODE_PRIVATE)
    private val list = ListSerializer(PlannedAlert.serializer())
    private var matches = read("matches") { SportJson.decodeFromString(list, it) }.orEmpty()
    private var known = read("releases") { SportJson.decodeFromString(KnownReleases.serializer(), it) } ?: KnownReleases()
    private val turn = Mutex()
    private var planned = 0L

    private val _state = MutableStateFlow(AlertState(saved.getBoolean("wantsMatches", true), saved.getBoolean("wantsReleases", true)))
    val state = _state.asStateFlow()

    private fun <T> read(key: String, how: (String) -> T): T? = saved.getString(key, null)?.let { runCatching { how(it) }.getOrNull() }

    fun start() {
        show()
        // Someone may star several teams in a row.
        app.background.launch { var waiting: Job? = null; app.sport.follows.drop(1).collect { waiting?.cancel(); waiting = launch { delay(2_000); refresh(force = true) } } }
        app.background.launch { app.subscription.flatMapLatest { it.live.state }.map { it.guide }.distinctUntilChanged().drop(1).collect { if (planned > 0) refresh(force = true) } }
    }

    fun wantMatches(isOn: Boolean) { saved.edit { putBoolean("wantsMatches", isOn) }; _state.value = _state.value.copy(matches = isOn); changed() }
    fun wantReleases(isOn: Boolean) { saved.edit { putBoolean("wantsReleases", isOn) }; _state.value = _state.value.copy(releases = isOn); changed() }
    private fun changed() { show(); app.background.launch { refresh(force = true) } }

    /** When the app opens, and every few hours without it. */
    suspend fun refresh(force: Boolean = false) {
        if (isTv(app)) return
        val now = System.currentTimeMillis()
        if (!force && now - planned < 3_600_000) return
        AlertJob.schedule(app)
        turn.withLock {
            _state.value = _state.value.copy(isPlanning = true)
            try {
                if (state.value.matches) {
                    app.live.open()
                    // Without its guide read, a subscription seems to show nothing.
                    withTimeoutOrNull(120_000) { app.live.state.first { it.opened && it.reading == com.ari1008.tribune.live.Reading.NOTHING } }
                    SportAlertPlanner(app.sports, app.broadcasts, app.resources, ::hour).alerts(app.sport.follows.value)?.let { matches = it; saved.edit { putString("matches", SportJson.encodeToString(list, it)) } }
                }
                if (state.value.releases && now - known.at >= 12 * 3_600_000L) checkReleases(now)
                planned = now
            } catch (e: CancellationException) { throw e } catch (_: Exception) { } finally { show(); _state.value = _state.value.copy(isPlanning = false) }
        }
    }

    private suspend fun checkReleases(now: Long) {
        val liked = app.server.value?.liked() ?: return
        val (updated, news) = ReleaseWatch(app.releases).check(liked, known, now)
        known = updated
        saved.edit { putString("releases", SportJson.encodeToString(KnownReleases.serializer(), updated)) }
        for (release in news) tell(PlannedAlert(release.id, now, name(release), release.day?.let { app.getString(R.string.release_coming, longDay(it)) } ?: app.getString(R.string.release_announced)))
    }

    fun name(release: Release): String = if (release.season != null) app.getString(R.string.release_season, release.title, release.season) else release.title
    fun longDay(day: LocalDate): String = day.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(app.resources.configuration.locales[0]))
    private fun hour(time: Long) = android.text.format.DateFormat.getTimeFormat(app).format(Date(time))

    /** Everything waiting for its time. */
    private fun waiting(): List<PlannedAlert> {
        val days = if (state.value.releases) known.known.values.mapNotNull { r -> r.day?.let { PlannedAlert(r.id + "/day", noon(it), name(r), app.getString(R.string.release_today)) } } else emptyList()
        return (if (state.value.matches) matches else emptyList()) + days
    }

    /** Puts the next alarm, and says what comes. */
    private fun show(now: Long = System.currentTimeMillis()) {
        _state.value = _state.value.copy(coming = if (state.value.matches) matches.filter { it.at > now }.sortedBy { it.at } else emptyList(), soon = if (state.value.releases) known.coming(LocalDate.now()) else emptyList())
        arm(waiting().filter { it.at > saved.getLong("told", 0) }.minOfOrNull { it.at })
    }

    /** At the alarm, and after a restart. One that is late by more than its worth is dropped: the match has begun long ago. */
    fun ring() {
        val now = System.currentTimeMillis()
        val told = saved.getLong("told", 0)
        waiting().filter { it.at in (told + 1)..now && now - it.at < if (it.event != null) 45 * 60_000L else 12 * 3_600_000L }.forEach(::tell)
        saved.edit(commit = true) { putLong("told", now) }
        show(now)
    }

    private fun arm(at: Long?) {
        val alarms = app.getSystemService(AlarmManager::class.java)
        val wake = PendingIntent.getBroadcast(app, 1, Intent(app, AlertWaker::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        if (at == null || isTv(app)) return alarms.cancel(wake)
        if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, wake)
        else alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, wake)
    }

    private fun tell(alert: PlannedAlert) {
        val manager = app.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel(CHANNEL, app.getString(R.string.alerts), NotificationManager.IMPORTANCE_HIGH))
        val note: Notification = NotificationCompat.Builder(app, CHANNEL).setSmallIcon(R.drawable.ic_alert).setContentTitle(alert.title).setContentText(alert.text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(alert.text)).setPriority(NotificationCompat.PRIORITY_HIGH).setDefaults(NotificationCompat.DEFAULT_ALL)
            .setContentIntent(openMatch(app, alert.event, alert.id.hashCode())).setAutoCancel(true).build()
        runCatching { manager.notify("alert", alert.id.hashCode(), note) }
    }

    companion object { private const val CHANNEL = "alerts" }
}

/** Android TV shows no notification of ours, so nothing is planned there. */
internal fun isTv(context: Context) = context.packageManager.hasSystemFeature("android.software.leanback")

const val EXTRA_MATCH = "match"

/** Opens the app on a match, or as it was left. */
internal fun openMatch(context: Context, event: SportEvent?, request: Int): PendingIntent {
    val intent = Intent(context, MainActivity::class.java)
    if (event != null) intent.putExtra(EXTRA_MATCH, SportJson.encodeToString(SportEvent.serializer(), event.withoutResult))
    return PendingIntent.getActivity(context, request, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
}

/** The alarm, and what makes the system forget it. */
class AlertWaker : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = (context.applicationContext as TribuneApp).alerts.ring()
}

/** Looks for new matches a few times a day with the app closed. */
class AlertJob : JobService() {
    private var work: Job? = null
    override fun onStartJob(params: JobParameters): Boolean {
        val app = application as TribuneApp
        work = app.background.launch { app.alerts.refresh(); jobFinished(params, false) }
        return true
    }
    override fun onStopJob(params: JobParameters): Boolean { work?.cancel(); return true }

    companion object {
        private const val ID = 2
        fun schedule(context: Context) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (scheduler.allPendingJobs.any { it.id == ID }) return
            scheduler.schedule(JobInfo.Builder(ID, ComponentName(context, AlertJob::class.java)).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPeriodic(6 * 3_600_000L).setPersisted(true).build())
        }
    }
}
