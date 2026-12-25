// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.widgets

import android.content.ContentProvider
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.database.Cursor
import android.media.tv.TvContract.WatchNextPrograms
import android.net.Uri
import android.os.ParcelFileDescriptor
import androidx.annotation.RequiresApi
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import java.io.FileNotFoundException

/** The row an Android TV shows on its own home page, among those of the other apps. */
@RequiresApi(26)
class WatchNext(private val app: TribuneApp) {
    private class Shown(val row: Long, val positionMs: Long, /** The person took it off the row. */ val isRemoved: Boolean)

    fun show(titles: Map<Title, String?>) {
        val resolver = app.contentResolver
        val before = HashMap<String, Shown>()
        resolver.query(WatchNextPrograms.CONTENT_URI, arrayOf("_id", INTERNAL_ID, POSITION, BROWSABLE), null, null, null)?.use { row ->
            while (row.moveToNext()) before[row.getString(1) ?: continue] = Shown(row.getLong(0), row.getLong(2), row.getInt(3) == 0)
        }
        val now = System.currentTimeMillis()
        titles.entries.forEachIndexed { at, (title, still) ->
            val known = before.remove(title.id)
            val isSame = known != null && known.positionMs == title.positionMs
            // What was taken off comes back only once it is watched again.
            if (isSame && known.isRemoved) return@forEachIndexed
            val values = values(title, still)
            // The TV sorts all the apps by this: only what was just watched may move ahead.
            if (!isSame) values.put("last_engagement_time_utc_millis", now - at * 60_000L)
            if (known != null && !known.isRemoved) resolver.update(ContentUris.withAppendedId(WatchNextPrograms.CONTENT_URI, known.row), values, null, null)
            else { if (known != null) delete(known); resolver.insert(WatchNextPrograms.CONTENT_URI, values) }
        }
        before.values.forEach(::delete)
    }
    private fun delete(shown: Shown) { app.contentResolver.delete(ContentUris.withAppendedId(WatchNextPrograms.CONTENT_URI, shown.row), null, null) }

    private fun values(title: Title, still: String?) = ContentValues().apply {
        val isEpisode = title.kind == Kind.EPISODE
        put("type", if (isEpisode) WatchNextPrograms.TYPE_TV_EPISODE else WatchNextPrograms.TYPE_MOVIE)
        put("watch_next_type", if (title.positionMs > 0) WatchNextPrograms.WATCH_NEXT_TYPE_CONTINUE else WatchNextPrograms.WATCH_NEXT_TYPE_NEXT)
        put("title", title.headline)
        if (isEpisode) { put("episode_title", title.name); put("season_display_number", title.seasonNumber?.toString()); put("episode_display_number", title.number?.toString()) }
        put("short_description", title.overview?.take(300))
        put("poster_art_uri", still?.let { "content://${app.packageName}.pictures/$it" })
        put("poster_art_aspect_ratio", WatchNextPrograms.ASPECT_RATIO_16_9)
        put("intent_uri", TribuneLink.play(app, title.id).toUri(Intent.URI_INTENT_SCHEME))
        put(INTERNAL_ID, title.id)
        put(POSITION, title.positionMs.toInt())
        put("duration_millis", title.runtimeMs.toInt())
    }

    private companion object { const val INTERNAL_ID = "internal_provider_id"; const val POSITION = "last_playback_position_millis"; const val BROWSABLE = "browsable" }
}

/** Hands the TV's home page the few pictures copied for it, by a name nobody can guess, and nothing else. */
class PictureProvider : ContentProvider() {
    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException()
        val file = uri.lastPathSegment?.let((context!!.applicationContext as TribuneApp).widgets.store::picture)?.takeIf { it.isFile } ?: throw FileNotFoundException()
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }
    override fun getType(uri: Uri) = "image/webp"
    override fun onCreate() = true
    override fun query(uri: Uri, projection: Array<String>?, selection: String?, args: Array<String>?, order: String?): Cursor? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<String>?) = 0
    override fun delete(uri: Uri, selection: String?, args: Array<String>?) = 0
}
