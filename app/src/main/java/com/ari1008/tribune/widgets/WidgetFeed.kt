// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.widgets

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.os.Build
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.allowHardware
import coil3.toBitmap
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.alerts.isTv
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.sport.EventState
import com.ari1008.tribune.sport.MatchSpotlight
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.dayOf
import java.time.ZoneId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** Keeps the widgets, and the row of an Android TV's home page, in step with the server and the followed teams. */
class WidgetFeed(private val app: TribuneApp) {
    val store = WidgetStore(app.filesDir.resolve("widgets"))
    private val turn = Mutex()
    private val manager: AppWidgetManager? = AppWidgetManager.getInstance(app)
    internal fun ids(of: Class<*>): IntArray = runCatching { manager?.getAppWidgetIds(ComponentName(app, of)) }.getOrNull() ?: IntArray(0)
    private val hasPosters get() = ids(ToWatchWidget::class.java).isNotEmpty() || ids(ArrivalsWidget::class.java).isNotEmpty()
    private val hasTeams get() = ids(TeamsWidget::class.java).isNotEmpty()

    @OptIn(FlowPreview::class)
    fun start() {
        app.background.launch {
            app.server.collectLatest { server ->
                if (server == null) clear() else server.changes.debounce(3_000).collect { refreshTitles() }
            }
        }
        app.background.launch { combine(app.sport.follows, app.sport.scores) { _, _ -> }.drop(1).debounce(1_500).collect { refreshTeams() } }
    }

    /** False when the server did not answer: what was there stays. */
    suspend fun refreshTitles(): Boolean = turn.withLock {
        val tv = isTv(app) && Build.VERSION.SDK_INT >= 26
        if (!hasPosters && !tv) return@withLock true
        val server = app.server.value ?: return@withLock true
        val home = try { server.home() } catch (e: CancellationException) { throw e } catch (_: Exception) { return@withLock false }
        if (tv) {
            // The TV's own page is only shown what was started, or comes next.
            val shown = home.resume.take(WidgetTitles.LIMIT)
            val stills = shown.associateWith { title -> (title.still ?: title.backdrop)?.let { copy(it, 640, 360) } }
            if (app.server.value === server) withContext(Dispatchers.IO) { runCatching { WatchNext(app).show(stills) }; store.keepOnly(stills.values.filterNotNull().toSet()) }
            return@withLock true
        }
        val favorites = try { server.favorites() } catch (e: CancellationException) { throw e } catch (_: Exception) { emptyList<Title>() }
        val toWatch = WidgetTitles.toWatch(home.resume, favorites); val arrivals = WidgetTitles.arrivals(home.rows.map { it.titles })
        val posters = (toWatch + arrivals).mapNotNull { it.poster }.distinct().mapNotNullTo(HashSet()) { copy(it, 240, 360) }
        // Signed out meanwhile.
        if (app.server.value !== server) return@withLock true
        withContext(Dispatchers.IO) { store.write(WidgetTitles(toWatch.map(WidgetTitles::of), arrivals.map(WidgetTitles::of))); store.keepOnly(posters) }
        drawTitles()
        true
    }

    /** A picture as a small file: a widget can neither sign in nor wait. Null when it can't be read. */
    private suspend fun copy(picture: Picture, width: Int, height: Int): String? {
        val name = WidgetTitles.fileName(picture)
        val file = store.picture(name) ?: return null
        if (file.exists()) return name
        val image = SingletonImageLoader.get(app).execute(ImageRequest.Builder(app).data(picture.sized(width)).size(width, height).allowHardware(false).build()).image ?: return null
        return withContext(Dispatchers.IO) {
            runCatching { file.parentFile?.mkdirs(); file.outputStream().use { @Suppress("DEPRECATION") image.toBitmap().compress(Bitmap.CompressFormat.WEBP, 85, it) }; name }.onFailure { file.delete() }.getOrNull()
        }
    }

    fun drawTitles() {
        val titles = store.read()
        for ((kind, list) in listOf(ToWatchWidget::class.java to titles.toWatch, ArrivalsWidget::class.java to titles.arrivals))
            for (id in ids(kind)) manager?.updateAppWidget(id, posterViews(app, store, manager.getAppWidgetOptions(id), kind == ArrivalsWidget::class.java, list, app.server.value != null))
    }

    private suspend fun clear() = turn.withLock {
        withContext(Dispatchers.IO) { store.write(WidgetTitles()); store.keepOnly(emptySet()); if (isTv(app) && Build.VERSION.SDK_INT >= 26) runCatching { WatchNext(app).show(emptyMap()) } }
        if (hasPosters) drawTitles()
    }

    // Teams

    /** Shows each team's match, then says when to look again. */
    suspend fun refreshTeams() {
        if (!hasTeams) return
        val teams = app.sport.follows.value.teams
        val now = System.currentTimeMillis()
        val picks = teams.take(TEAM_LIMIT).mapNotNull { team ->
            val competition = team.competition ?: return@mapNotNull null
            val schedule = try { app.sports.schedule(team, competition) } catch (e: CancellationException) { throw e } catch (_: Exception) { return@mapNotNull null }
            MatchSpotlight.pick(schedule, now)?.let { current(it, now) }
        }
        val shown = MatchSpotlight.ordered(picks, now).take(3).map(app.sport.scores.value::shown)
        val crests = HashMap<String, Bitmap?>()
        for (side in shown.flatMap { it.sides }) crests.getOrPut(side.team.id) {
            side.team.logo?.let { logo -> SingletonImageLoader.get(app).execute(ImageRequest.Builder(app).data(logo).size(72).allowHardware(false).build()).image?.toBitmap() }
        }
        // Without an answer, the matches already there stay.
        if (shown.isNotEmpty() || teams.isEmpty() || !hasDrawnTeams) {
            hasDrawnTeams = true
            for (id in ids(TeamsWidget::class.java)) manager?.updateAppWidget(id, teamViews(app, manager.getAppWidgetOptions(id), shown, crests, teams.isEmpty()))
        }
        if (teams.isNotEmpty()) WidgetJob.teams(app, if (shown.isEmpty()) 1_800_000 else MatchSpotlight.nextLook(shown, now))
    }
    private var hasDrawnTeams = false

    /** A team's schedule lags behind the scoreboard while a match is on. */
    private suspend fun current(event: SportEvent, now: Long): SportEvent {
        if (event.state == EventState.FINISHED || event.start > now) return event
        val zone = ZoneId.systemDefault(); val day = dayOf(event.start)
        return try {
            app.sports.events(event.competition ?: return event, day.atStartOfDay(zone).toInstant().toEpochMilli(), day.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()).firstOrNull { it.id == event.id }
        } catch (e: CancellationException) { throw e } catch (_: Exception) { null } ?: event
    }

    private companion object { /** Each team costs a request or two. */ const val TEAM_LIMIT = 6 }
}

/** Reads again with the app closed. */
class WidgetJob : JobService() {
    private var work: Job? = null
    override fun onStartJob(params: JobParameters): Boolean {
        val app = application as TribuneApp
        // Told before the next look at the teams is planned: planning a job again stops the one under way.
        work = app.background.launch {
            if (params.jobId == TEAMS) { jobFinished(params, false); app.widgets.refreshTeams() } else { app.widgets.refreshTitles(); jobFinished(params, false) }
        }
        return true
    }
    override fun onStopJob(params: JobParameters): Boolean { work?.cancel(); return true }

    companion object {
        private const val TITLES = 3
        private const val TEAMS = 4
        private fun job(context: Context, id: Int) = JobInfo.Builder(id, ComponentName(context, WidgetJob::class.java)).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true)
        fun titles(context: Context) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (scheduler.allPendingJobs.none { it.id == TITLES }) scheduler.schedule(job(context, TITLES).setPeriodic(3 * 3_600_000L).build())
        }
        fun teams(context: Context, waitMs: Long) { context.getSystemService(JobScheduler::class.java).schedule(job(context, TEAMS).setMinimumLatency(waitMs).setOverrideDeadline(waitMs + waitMs / 2 + 60_000).build()) }
        fun stop(context: Context, teams: Boolean) = context.getSystemService(JobScheduler::class.java).cancel(if (teams) TEAMS else TITLES)
    }
}
