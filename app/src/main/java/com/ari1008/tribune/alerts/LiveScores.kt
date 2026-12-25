// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.alerts

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.allowHardware
import coil3.toBitmap
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.sport.Competition
import com.ari1008.tribune.sport.EventState
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportsFeed
import com.ari1008.tribune.sport.dayOf
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.time.ZoneId
import java.util.Date

/** A match kept in the notifications, and when its score was last read. */
data class FollowedMatch(val event: SportEvent, val readAt: Long, /** When the final score leaves. */ val leavesAt: Long? = null)

/** Keeps the score of matches in the notifications: those the person asked for, and their teams' when the app opens during one. */
class LiveScores(private val app: TribuneApp, private val feed: SportsFeed) {
    private val saved = app.getSharedPreferences("scores", Context.MODE_PRIVATE)
    private val _matches = MutableStateFlow<Map<String, FollowedMatch>>(emptyMap())
    val matches = _matches.asStateFlow()
    private val _forTeams = MutableStateFlow(saved.getBoolean("teams", true))
    val forTeams = _forTeams.asStateFlow()
    fun wantTeams(isOn: Boolean) { saved.edit { putBoolean("teams", isOn) }; _forTeams.value = isOn }

    fun canFollow(event: SportEvent, now: Long = System.currentTimeMillis()): Boolean = !isTv(app) && event.canBeFollowed(now) && app.getSystemService(NotificationManager::class.java).areNotificationsEnabled()

    fun follow(event: SportEvent) {
        if (event.id in _matches.value) return
        // One swiped away does not come back by itself.
        saved.edit { putString("offered", (offered() + event.id).takeLast(50).joinToString("\n")) }
        _matches.value += event.id to FollowedMatch(event, System.currentTimeMillis())
        ScoreService.start(app)
    }
    fun leave(id: String) { _matches.value -= id }
    private fun offered() = saved.getString("offered", "").orEmpty().lines().filter { it.isNotEmpty() }

    /** The app is in front. */
    suspend fun cameForward() {
        if (isTv(app) || !forTeams.value || app.sport.scores.value.isOn) return
        val follows = app.sport.follows.value
        if (follows.teams.isEmpty()) return
        val now = System.currentTimeMillis()
        // A club also plays in cups: look in all its sport's competitions.
        val sports = follows.teams.mapNotNullTo(HashSet()) { it.competition?.sport }
        val live = coroutineScope { Competition.all.filter { it.hasLiveScores && it.sport in sports }.map { c -> async { today(c, now).orEmpty() } }.awaitAll() }.flatten()
        val offered = offered()
        live.filter { it.isLive && follows.hasTeamOf(it) && it.id !in offered && canFollow(it, now) }.forEach(::follow)
    }

    private suspend fun today(competition: Competition, time: Long): List<SportEvent>? {
        val zone = ZoneId.systemDefault()
        val day = dayOf(time)
        return try { feed.events(competition, day.atStartOfDay(zone).toInstant().toEpochMilli(), day.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()) } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
    }

    /** Reads the scores again. Without an answer, the one shown gets old and says so. */
    suspend fun update() {
        for ((id, match) in _matches.value) {
            val now = System.currentTimeMillis()
            if (match.leavesAt != null) { if (now >= match.leavesAt) leave(id); continue }
            val event = today(match.event.competition ?: continue, match.event.start)?.firstOrNull { it.id == id }
            // Taken away meanwhile.
            if (id !in _matches.value) continue
            if (event != null) _matches.value += id to FollowedMatch(event, now, if (event.state == EventState.FINISHED || event.state == EventState.POSTPONED) now + 1_800_000 else null)
            else if (now - match.readAt > 3 * 3_600_000L) leave(id)
        }
    }
}

/** A match with two sides and a score read as it goes, on now or within four hours. */
internal fun SportEvent.canBeFollowed(now: Long) = home != null && away != null && competition?.hasLiveScores == true && (isLive || state == EventState.SCHEDULED && hasTime && start - now < 4 * 3_600_000L)

/** Reads the scores for as long as one is shown. Only this keeps the app going behind the others. */
class ScoreService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val scores get() = (application as TribuneApp).scores
    private val awake = Channel<Unit>(Channel.CONFLATED)
    private val pictures = HashMap<String, Bitmap?>()
    private var following = false
    private var first: String? = null
    /** Nothing is read with the screen off: whoever turns it on wants the score of now. */
    private val screen = object : BroadcastReceiver() { override fun onReceive(context: Context, intent: Intent) { awake.trySend(Unit) } }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == GONE) { intent.getStringExtra("id")?.let(scores::leave); if (scores.matches.value.isEmpty()) stopSelf(); return START_NOT_STICKY }
        val top = scores.matches.value.values.firstOrNull()
        if (first == null) first = top?.event?.id
        val shown = first?.let { scores.matches.value[it] } ?: top
        try {
            ServiceCompat.startForeground(this, (shown?.event?.id ?: "none").hashCode(), notification(shown), if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0)
        } catch (_: IllegalStateException) { stopSelf(); return START_NOT_STICKY }
        if (top == null) { stopSelf(); return START_NOT_STICKY }
        if (following) return START_NOT_STICKY
        following = true
        ContextCompat.registerReceiver(this, screen, IntentFilter(Intent.ACTION_SCREEN_ON), ContextCompat.RECEIVER_NOT_EXPORTED)
        val manager = getSystemService(NotificationManager::class.java)
        scope.launch {
            var before = emptyMap<String, FollowedMatch>()
            scores.matches.collect { now ->
                (before.keys - now.keys).forEach { manager.cancel(it.hashCode()) }
                if (now.isEmpty()) { ServiceCompat.stopForeground(this@ScoreService, ServiceCompat.STOP_FOREGROUND_REMOVE); stopSelf(); return@collect }
                // The system ties this service to one of them: another takes over when that one leaves.
                if (first !in now) { first = now.keys.first(); try { ServiceCompat.startForeground(this@ScoreService, first.hashCode(), notification(now.getValue(first!!)), if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0) } catch (_: IllegalStateException) { } }
                now.forEach { (id, match) -> if (before[id] != match) manager.notify(id.hashCode(), notification(match)) }
                before = now
                now.values.forEach { crests(it.event) }
            }
        }
        scope.launch { while (true) { scores.update(); withTimeoutOrNull(30_000) { awake.receive() } } }
        return START_NOT_STICKY
    }

    override fun onDestroy() { scope.cancel(); if (following) runCatching { unregisterReceiver(screen) } }

    /** Both crests in one picture, once they are read. */
    private fun crests(event: SportEvent) {
        if (event.id in pictures) return
        pictures[event.id] = null
        scope.launch {
            val both = event.sides.take(2).map { side ->
                val result = SingletonImageLoader.get(this@ScoreService).execute(ImageRequest.Builder(this@ScoreService).data(side.team.logo ?: return@launch).size(96).allowHardware(false).build())
                result.image?.toBitmap() ?: return@launch
            }
            pictures[event.id] = Bitmap.createBitmap(192, 192, Bitmap.Config.ARGB_8888).also { whole ->
                val canvas = Canvas(whole)
                val smooth = Paint(Paint.FILTER_BITMAP_FLAG)
                canvas.drawBitmap(both[0], null, Rect(0, 0, 112, 112), smooth)
                canvas.drawBitmap(both[1], null, Rect(80, 80, 192, 192), smooth)
            }
            scores.matches.value[event.id]?.let { getSystemService(NotificationManager::class.java).notify(event.id.hashCode(), notification(it)) }
        }
    }

    private fun notification(match: FollowedMatch?): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel(CHANNEL, getString(R.string.score_channel), NotificationManager.IMPORTANCE_DEFAULT).apply { setSound(null, null); enableVibration(false) })
        val note = NotificationCompat.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_alert).setSilent(true).setOnlyAlertOnce(true).setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        val event = match?.event ?: return note.setContentTitle(getString(R.string.score_channel)).build()
        val home = event.home!!; val away = event.away!!
        val hasScore = home.score != null && away.score != null
        val hour = android.text.format.DateFormat.getTimeFormat(this).format(Date(event.start))
        val status = when {
            event.isLive && System.currentTimeMillis() - match.readAt > 180_000 -> getString(R.string.score_old)
            event.isLive -> event.clock?.say(resources) ?: getString(R.string.live_badge)
            event.state == EventState.FINISHED -> getString(R.string.sport_finished)
            event.state == EventState.POSTPONED -> getString(R.string.sport_postponed)
            else -> hour
        }
        val id = event.id.hashCode()
        val gone = PendingIntent.getService(this, id, Intent(this, ScoreService::class.java).setAction(GONE).putExtra("id", event.id), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return note.setContentTitle(if (hasScore) "${home.team.shortName} ${home.score} – ${away.score} ${away.team.shortName}" else "${home.team.shortName} – ${away.team.shortName}")
            .setContentText("$status · ${event.competition?.name?.say(resources).orEmpty()}").setLargeIcon(pictures[event.id]).setContentIntent(openMatch(this, event, id)).setDeleteIntent(gone)
            .addAction(0, getString(R.string.score_leave), gone)
            // Android 16 keeps these in sight at the top of the screen, as it does for a ride or a delivery.
            .setOngoing(true).setRequestPromotedOngoing(true).setShortCriticalText(if (hasScore) "${home.score}-${away.score}" else hour)
            .setShowWhen(false).build()
    }

    companion object {
        private const val CHANNEL = "scores"
        private const val GONE = "gone"
        fun start(context: Context) { try { ContextCompat.startForegroundService(context, Intent(context, ScoreService::class.java)) } catch (_: IllegalStateException) { } }
    }
}
