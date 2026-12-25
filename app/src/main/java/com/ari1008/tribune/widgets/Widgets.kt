// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.widgets

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import androidx.core.graphics.createBitmap
import androidx.core.net.toUri
import com.ari1008.tribune.MainActivity
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.alerts.openMatch
import com.ari1008.tribune.sport.EventState
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.ui.Page
import java.util.Date
import kotlinx.coroutines.launch

private val Context.tribune get() = applicationContext as TribuneApp

/** Films and series as posters. The app draws them; the server is read behind. */
abstract class PosterWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val app = context.tribune
        app.widgets.drawTitles()
        app.background.launch { app.widgets.refreshTitles() }
        WidgetJob.titles(context)
    }
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) = context.tribune.widgets.drawTitles()
    override fun onDisabled(context: Context) { if (listOf(ToWatchWidget::class.java, ArrivalsWidget::class.java).all { context.tribune.widgets.ids(it).isEmpty() }) WidgetJob.stop(context, teams = false) }
}
/** What was started, then the person's list. */
class ToWatchWidget : PosterWidget()
/** What the libraries got last. */
class ArrivalsWidget : PosterWidget()

/** The followed teams' current, last or next match. */
class TeamsWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = context.tribune.run { background.launch { widgets.refreshTeams() }; Unit }
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) = onUpdate(context, manager, intArrayOf(id))
    override fun onDisabled(context: Context) = WidgetJob.stop(context, teams = true)
}

/** A page of the app, asked for from the home page of the device. */
object TribuneLink {
    fun title(context: Context, id: String) = intent(context, "title", id)
    fun play(context: Context, id: String) = intent(context, "play", id)
    private fun intent(context: Context, what: String, id: String): Intent = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_VIEW).setData("tribune://$what".toUri().buildUpon().appendPath(id).build())
    fun page(intent: Intent): Page? {
        val link = intent.data?.takeIf { it.scheme == "tribune" } ?: return null
        val id = link.lastPathSegment ?: return null
        return when (link.host) { "title" -> Page.Detail(id); "play" -> Page.Play(id); else -> null }
    }
}

/** The size of a widget held upright, in dp. */
private val Bundle.wide get() = getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
private val Bundle.high get() = getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 150)

internal fun posterViews(context: Context, store: WidgetStore, size: Bundle, ofArrivals: Boolean, titles: List<WidgetTitle>, isSignedIn: Boolean): RemoteViews {
    val views = RemoteViews(context.packageName, R.layout.widget_posters)
    views.setTextViewText(R.id.heading, context.getString(if (ofArrivals) R.string.widget_arrivals else R.string.widget_to_watch))
    views.setOnClickPendingIntent(android.R.id.background, openMatch(context, null, 0))
    views.removeAllViews(R.id.rows)
    val hasTitles = titles.isNotEmpty()
    views.setViewVisibility(R.id.empty, if (hasTitles) View.GONE else View.VISIBLE)
    views.setViewVisibility(R.id.rows, if (hasTitles) View.VISIBLE else View.GONE)
    if (!hasTitles) {
        views.setTextViewText(R.id.empty, context.getString(if (!isSignedIn) R.string.widget_signed_out else if (ofArrivals) R.string.widget_nothing_new else R.string.widget_nothing_started))
        return views
    }
    val lines = if (size.high >= 300) 2 else 1
    // As many posters as their height leaves room for.
    val posterWidth = ((size.high - 44) / lines - 20).coerceAtLeast(40) * 2 / 3 + 8
    val across = ((size.wide - 16) / posterWidth).coerceIn(1, WidgetTitles.LIMIT / lines)
    for (line in titles.take(across * lines).chunked(across)) {
        val row = RemoteViews(context.packageName, R.layout.widget_row)
        for (title in line) {
            val tile = RemoteViews(context.packageName, R.layout.widget_poster)
            tile.setImageViewBitmap(R.id.poster, poster(title, title.poster?.let(store::picture)?.path))
            tile.setTextViewText(R.id.name, title.name)
            tile.setContentDescription(R.id.tile, listOfNotNull(title.name, title.detail).joinToString(", "))
            tile.setOnClickPendingIntent(R.id.tile, PendingIntent.getActivity(context, 0, TribuneLink.title(context, title.id), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            row.addView(R.id.row, tile)
        }
        // The last line keeps the width of the first.
        repeat(across - line.size) { row.addView(R.id.row, RemoteViews(context.packageName, R.layout.widget_gap)) }
        views.addView(R.id.rows, row)
    }
    return views
}

/** The poster with its corners and how far it was watched: a widget can draw neither. */
private fun poster(title: WidgetTitle, path: String?): Bitmap {
    val whole = createBitmap(200, 300)
    val canvas = Canvas(whole)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    canvas.clipPath(Path().apply { addRoundRect(RectF(0f, 0f, 200f, 300f), 18f, 18f, Path.Direction.CW) })
    canvas.drawColor(0xFF2C2C30.toInt())
    path?.let(BitmapFactory::decodeFile)?.let { image ->
        val scale = maxOf(200f / image.width, 300f / image.height)
        val x = (200 - image.width * scale) / 2; val y = (300 - image.height * scale) / 2
        canvas.drawBitmap(image, null, RectF(x, y, x + image.width * scale, y + image.height * scale), paint)
    }
    if (title.progress > 0) {
        canvas.drawRoundRect(RectF(14f, 280f, 186f, 288f), 4f, 4f, paint.apply { color = 0x66FFFFFF })
        canvas.drawRoundRect(RectF(14f, 280f, 14 + 172 * title.progress.coerceIn(0.04f, 1f), 288f), 4f, 4f, paint.apply { color = 0xFFFFFFFF.toInt() })
    }
    return whole
}

internal fun teamViews(context: Context, size: Bundle, events: List<SportEvent>, crests: Map<String, Bitmap?>, followsNobody: Boolean): RemoteViews {
    val views = RemoteViews(context.packageName, R.layout.widget_teams)
    views.setOnClickPendingIntent(android.R.id.background, openMatch(context, null, 0))
    views.removeAllViews(R.id.rows)
    views.setViewVisibility(R.id.empty, if (events.isEmpty()) View.VISIBLE else View.GONE)
    views.setTextViewText(R.id.empty, context.getString(if (followsNobody) R.string.widget_no_team else R.string.widget_no_match))
    val isWide = size.wide >= 230
    for (event in events.take(if (isWide) (size.high / 62).coerceIn(1, 3) else 1)) {
        val home = event.home ?: continue; val away = event.away ?: continue
        val row = RemoteViews(context.packageName, if (isWide) R.layout.widget_match_wide else R.layout.widget_match)
        for ((side, name, crest) in listOf(Triple(home, R.id.home, R.id.home_crest), Triple(away, R.id.away, R.id.away_crest))) {
            row.setTextViewText(name, side.team.shortName)
            crests[side.team.id]?.let { row.setImageViewBitmap(crest, it) }
        }
        val hasScore = home.score != null && away.score != null
        if (isWide) { row.setTextViewText(R.id.score, if (hasScore) "${home.score} – ${away.score}" else "–") }
        else {
            row.setTextViewText(R.id.home_score, home.score.orEmpty()); row.setTextViewText(R.id.away_score, away.score.orEmpty())
            row.setTextViewText(R.id.competition, event.competition?.name?.say(context.resources).orEmpty())
        }
        row.setTextViewText(R.id.status, status(context, event))
        row.setTextColor(R.id.status, if (event.isLive) 0xFFFF5A52.toInt() else 0xFFB0B0B6.toInt())
        row.setOnClickPendingIntent(R.id.match, openMatch(context, event, event.id.hashCode()))
        views.addView(R.id.rows, row)
    }
    return views
}

private fun status(context: Context, event: SportEvent): String = when (event.state) {
    // The system decides when a widget looks again: the minute shown would be of long ago.
    EventState.LIVE -> context.getString(R.string.live_badge)
    EventState.FINISHED -> context.getString(R.string.sport_finished)
    EventState.POSTPONED -> context.getString(R.string.sport_postponed)
    EventState.SCHEDULED -> Date(event.start).let { start ->
        val day = java.text.SimpleDateFormat(android.text.format.DateFormat.getBestDateTimePattern(context.resources.configuration.locales[0], "EEEdMMM"), context.resources.configuration.locales[0]).format(start)
        if (event.hasTime) "$day · ${android.text.format.DateFormat.getTimeFormat(context).format(start)}" else day
    }
}
