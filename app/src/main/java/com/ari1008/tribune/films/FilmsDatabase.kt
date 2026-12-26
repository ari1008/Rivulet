// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.films

import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.database.sqlite.SQLiteStatement
import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitlePage
import com.ari1008.tribune.live.plain
import com.ari1008.tribune.locks.AdultShield
import com.ari1008.tribune.locks.FolderCount
import kotlinx.serialization.encodeToString

data class FilmFolder(val id: String, val name: String)
/** What a list says of a title that its page or the player needs. */
data class Listed(val title: Title, val container: String?)

/**
 * The films and series of the subscription, on the device: a launch shows them at once, and 60,000 titles stay out of
 * memory. Beside them, what was watched and kept. The lists hold no login.
 */
class FilmsDatabase(context: Context, name: String = "films.db") : SQLiteOpenHelper(context, name, null, 1) {
    init { setWriteAheadLoggingEnabled(true) }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            "CREATE TABLE titles(series INTEGER, id TEXT, name TEXT, sort TEXT, plain TEXT, year INTEGER, rating REAL, added INTEGER, " +
                "poster TEXT, backdrop TEXT, container TEXT, adult INTEGER, hidden INTEGER DEFAULT 0, PRIMARY KEY(series, id)) WITHOUT ROWID",
        )
        db.execSQL("CREATE INDEX bySort ON titles(series, sort)")
        db.execSQL("CREATE INDEX byAdded ON titles(series, added)")
        db.execSQL("CREATE TABLE folders(series INTEGER, id TEXT, place INTEGER, name TEXT, PRIMARY KEY(series, id)) WITHOUT ROWID")
        db.execSQL("CREATE TABLE members(series INTEGER, folder TEXT, title TEXT, PRIMARY KEY(series, folder, title)) WITHOUT ROWID")
        db.execSQL("CREATE INDEX byTitle ON members(series, title)")
        db.own("")
    }

    /** What one person watched and kept. The tables of the first have the plain names. */
    private fun SQLiteDatabase.own(mark: String) {
        execSQL("CREATE TABLE IF NOT EXISTS watched$mark(id TEXT PRIMARY KEY, position INTEGER, duration INTEGER, played INTEGER, viewed INTEGER) WITHOUT ROWID")
        execSQL("CREATE TABLE IF NOT EXISTS favorites$mark(id TEXT PRIMARY KEY, kept INTEGER) WITHOUT ROWID")
        // A film under way, or the episode a series is at: one card for each film or series.
        execSQL("CREATE TABLE IF NOT EXISTS cards$mark(card TEXT PRIMARY KEY, id TEXT, title TEXT) WITHOUT ROWID")
    }
    @Volatile private var mark = ""
    private val watched get() = "watched$mark"
    private val favorites get() = "favorites$mark"
    private val cards get() = "cards$mark"
    private fun mark(viewer: String?) = if (viewer == null) "" else "_" + viewer.filter { it.isLetterOrDigit() }
    fun use(viewer: String?) { val new = mark(viewer); if (new.isNotEmpty()) writableDatabase.own(new); mark = new }
    fun forget(viewer: String) = writableDatabase.whole { for (table in listOf("watched", "favorites", "cards")) execSQL("DROP TABLE IF EXISTS $table${mark(viewer)}") }
    private fun SQLiteDatabase.everyones(): List<String> = rawQuery("SELECT name FROM sqlite_master WHERE type='table'", null).use { row ->
        buildList { while (row.moveToNext()) row.getString(0).let { if (it.substringBefore('_') in setOf("watched", "favorites", "cards")) add(it) } }
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    private inline fun SQLiteDatabase.whole(work: SQLiteDatabase.() -> Unit) {
        beginTransactionNonExclusive()
        try { work(); setTransactionSuccessful() } finally { endTransaction() }
    }

    private fun SQLiteStatement.text(at: Int, value: String?) = if (value == null) bindNull(at) else bindString(at, value)
    private fun kind(ofSeries: Boolean) = if (ofSeries) 1 else 0

    // The lists

    fun clear() = writableDatabase.whole { for (table in listOf("titles", "folders", "members") + everyones()) delete(table, null, null) }

    /** Replaces one list in one go: until it is whole, the pages keep reading the old one. [shield] is asked once the new folders are counted. */
    fun replace(ofSeries: Boolean, folders: Map<String, String>, shield: (Map<String, FolderCount>) -> AdultShield, fill: (add: (PanelTitle) -> Unit) -> Unit) = writableDatabase.whole {
        val which = arrayOf("${kind(ofSeries)}")
        for (table in listOf("titles", "folders", "members")) delete(table, "series=?", which)
        val folder = compileStatement("INSERT INTO folders VALUES(?,?,?,?)")
        folders.entries.forEachIndexed { i, (id, name) ->
            folder.bindLong(1, kind(ofSeries).toLong()); folder.bindString(2, id); folder.bindLong(3, i.toLong()); folder.bindString(4, name); folder.executeInsert()
        }
        folder.close()
        val row = compileStatement("INSERT OR IGNORE INTO titles(series,id,name,sort,plain,year,rating,added,poster,backdrop,container,adult) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)")
        val member = compileStatement("INSERT OR IGNORE INTO members VALUES(?,?,?)")
        fill { t ->
            row.bindLong(1, kind(ofSeries).toLong()); row.bindString(2, t.id); row.bindString(3, t.name); row.bindString(4, plain(t.sortName)); row.bindString(5, plain(t.name))
            if (t.year == null) row.bindNull(6) else row.bindLong(6, t.year.toLong())
            if (t.rating == null) row.bindNull(7) else row.bindDouble(7, t.rating)
            row.bindLong(8, t.added); row.text(9, t.poster); row.text(10, t.backdrop); row.text(11, t.container); row.bindLong(12, if (t.isAdult) 1 else 0)
            row.executeInsert()
            for (id in t.folders) { member.bindLong(1, kind(ofSeries).toLong()); member.bindString(2, id); member.bindString(3, t.id); member.executeInsert() }
        }
        row.close(); member.close()
        hide(shield(counts(this)))
    }

    fun counts(): Map<String, FolderCount> = counts(readableDatabase)

    private fun counts(db: SQLiteDatabase): Map<String, FolderCount> = db.rawQuery(
        "SELECT f.name, COUNT(*), SUM(t.adult) FROM members m JOIN folders f ON f.series=m.series AND f.id=m.folder JOIN titles t ON t.series=m.series AND t.id=m.title GROUP BY f.name", null,
    ).use { row -> HashMap<String, FolderCount>().apply { while (row.moveToNext()) put(row.getString(0), FolderCount(row.getInt(1), row.getInt(2))) } }

    /** Writes which titles the adult lock hides while it is shut, so that no list has to work it out. */
    fun apply(shield: AdultShield) = writableDatabase.whole { hide(shield) }

    private fun SQLiteDatabase.hide(shield: AdultShield) {
        execSQL("CREATE TEMP TABLE IF NOT EXISTS shut(name TEXT PRIMARY KEY)")
        execSQL("CREATE TEMP TABLE IF NOT EXISTS cleared(name TEXT PRIMARY KEY)")
        for ((table, names) in listOf("shut" to shield.folders, "cleared" to shield.cleared)) {
            execSQL("DELETE FROM $table")
            for (name in names) execSQL("INSERT OR IGNORE INTO $table VALUES(?)", arrayOf(name))
        }
        fun inside(table: String) = "SELECT m.title FROM members m JOIN folders f ON f.series=m.series AND f.id=m.folder JOIN $table s ON s.name=f.name WHERE m.series="
        for (series in 0..1) execSQL(
            "UPDATE titles SET hidden=(id IN (${inside("shut")}$series) OR (adult=1 AND id NOT IN (${inside("cleared")}$series))) WHERE series=$series AND " +
                "hidden!=(id IN (${inside("shut")}$series) OR (adult=1 AND id NOT IN (${inside("cleared")}$series)))",
        )
    }

    // Reading. `open` is the adult lock: false leaves out what it hides.

    private fun seen(open: Boolean) = if (open) "" else " AND t.hidden=0"

    fun count(ofSeries: Boolean, open: Boolean): Int = number("SELECT COUNT(*) FROM titles t WHERE t.series=${kind(ofSeries)}${seen(open)}")
    private fun number(sql: String, args: Array<String>? = null): Int = readableDatabase.rawQuery(sql, args).use { if (it.moveToFirst()) it.getInt(0) else 0 }

    /** The folders that hold something to show, in the panel's order. One that is locked is not listed even when a title of it can be seen elsewhere. */
    fun folders(ofSeries: Boolean, shield: AdultShield): List<FilmFolder> = readableDatabase.rawQuery(
        "SELECT f.id, f.name FROM folders f WHERE f.series=${kind(ofSeries)} AND EXISTS(SELECT 1 FROM members m JOIN titles t ON t.series=m.series AND t.id=m.title " +
            "WHERE m.series=f.series AND m.folder=f.id${seen(shield.isOpen)}) ORDER BY f.place", null,
    ).use { row -> ArrayList<FilmFolder>().apply { while (row.moveToNext()) if (!shield.hides(listOf(row.getString(1)), false)) add(FilmFolder(row.getString(0), row.getString(1))) } }

    fun page(ofSeries: Boolean, folder: String?, sort: Sort, unwatchedOnly: Boolean, open: Boolean, start: Int, limit: Int): TitlePage {
        val from = if (folder == null) "titles t" else "members m JOIN titles t ON t.series=m.series AND t.id=m.title"
        val where = "t.series=${kind(ofSeries)}" + (if (folder == null) "" else " AND m.series=t.series AND m.folder=?") + seen(open) + if (unwatchedOnly) " AND COALESCE(w.played,0)=0" else ""
        val args = listOfNotNull(folder).toTypedArray()
        val order = when (sort) {
            Sort.TITLE -> "t.sort"
            Sort.ADDED -> "t.added DESC"
            Sort.RELEASED -> "t.year DESC, t.added DESC"
            Sort.RATING -> "t.rating DESC, t.added DESC"
        }
        return TitlePage(
            list(ofSeries, "SELECT $COLUMNS FROM $from ${watchedJoin(ofSeries)} WHERE $where ORDER BY $order, t.id LIMIT $limit OFFSET $start", args),
            if (start > 0) Int.MAX_VALUE else number("SELECT COUNT(*) FROM $from ${watchedJoin(ofSeries)} WHERE $where", args),
        )
    }

    /** Titles whose name has every word, those that begin with the text first. */
    fun search(text: String, ofSeries: Boolean, open: Boolean, limit: Int): List<Title> {
        val words = plain(text).split(' ').filter { it.isNotEmpty() }.map { it.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") }
        if (words.isEmpty()) return emptyList()
        val whole = words.joinToString(" ")
        return list(
            ofSeries, "SELECT $COLUMNS FROM titles t ${watchedJoin(ofSeries)} WHERE t.series=${kind(ofSeries)}${seen(open)}" + " AND t.plain LIKE ? ESCAPE '\\'".repeat(words.size) +
                " ORDER BY (t.sort LIKE ? ESCAPE '\\') DESC, (' '||t.plain LIKE ? ESCAPE '\\') DESC, length(t.sort), t.sort LIMIT $limit",
            (words.map { "%$it%" } + "$whole%" + "% ${words.first()}%").toTypedArray(),
        )
    }

    /** Others of the title's first folder, the best rated first. */
    fun similar(ofSeries: Boolean, id: String, open: Boolean, limit: Int): List<Title> = list(
        ofSeries, "SELECT $COLUMNS FROM members m JOIN titles t ON t.series=m.series AND t.id=m.title ${watchedJoin(ofSeries)} WHERE m.series=${kind(ofSeries)} " +
            "AND m.folder=(SELECT folder FROM members WHERE series=${kind(ofSeries)} AND title=? LIMIT 1) AND t.id!=?${seen(open)} ORDER BY t.rating DESC, t.added DESC LIMIT $limit", arrayOf(id, id),
    )

    fun listed(ofSeries: Boolean, id: String, open: Boolean): Listed? = readableDatabase.rawQuery(
        "SELECT $COLUMNS,t.container FROM titles t ${watchedJoin(ofSeries)} WHERE t.series=${kind(ofSeries)} AND t.id=?${seen(open)}", arrayOf(id),
    ).use { if (it.moveToFirst()) Listed(title(it, ofSeries), it.getString(12)) else null }

    /** The folders of a title, and whether the panel marks it as pornography: what the lock goes by. */
    fun place(ofSeries: Boolean, id: String): Pair<List<String>, Boolean> {
        val args = arrayOf("${kind(ofSeries)}", id)
        val folders = readableDatabase.rawQuery("SELECT f.name FROM members m JOIN folders f ON f.series=m.series AND f.id=m.folder WHERE m.series=? AND m.title=?", args)
            .use { row -> buildList { while (row.moveToNext()) add(row.getString(0)) } }
        return folders to (number("SELECT adult FROM titles WHERE series=? AND id=?", args) != 0)
    }

    private fun watchedJoin(ofSeries: Boolean) = "LEFT JOIN $watched w ON w.id='${prefix(ofSeries)}'||t.id LEFT JOIN $favorites k ON k.id='${prefix(ofSeries)}'||t.id"
    private fun prefix(ofSeries: Boolean) = if (ofSeries) PanelId.SERIES else PanelId.FILM

    private fun list(ofSeries: Boolean, sql: String, args: Array<String>): List<Title> =
        readableDatabase.rawQuery(sql, args).use { row -> ArrayList<Title>(row.count).apply { while (row.moveToNext()) add(title(row, ofSeries)) } }

    private fun title(row: Cursor, ofSeries: Boolean) = Title(
        id = prefix(ofSeries) + row.getString(0), kind = if (ofSeries) Kind.SERIES else Kind.MOVIE, name = row.getString(1),
        year = if (row.isNull(2)) null else row.getInt(2), score = if (row.isNull(3)) null else row.getDouble(3),
        poster = row.getString(4)?.let { Picture(it) }, backdrop = row.getString(5)?.let { Picture(it) }, still = row.getString(5)?.let { Picture(it) },
        positionMs = row.getLong(6), runtimeMs = row.getLong(7), played = row.getInt(8) == 1, favorite = !row.isNull(9),
    )

    // What was watched

    fun watched(id: String): Watched = watched(readableDatabase, id)
    private fun watched(db: SQLiteDatabase, id: String): Watched = db.rawQuery("SELECT position,duration,played,viewed FROM $watched WHERE id=?", arrayOf(id))
        .use { if (it.moveToFirst()) Watched(it.getLong(0), it.getLong(1), it.getInt(2) == 1, it.getLong(3)) else Watched() }

    fun watched(ids: List<String>): Map<String, Watched> = ids.associateWith { watched(it) }

    private fun SQLiteDatabase.keep(id: String, state: Watched) =
        execSQL("INSERT OR REPLACE INTO $watched VALUES(?,?,?,?,?)", arrayOf<Any>(id, state.positionMs, state.durationMs, if (state.isPlayed) 1 else 0, state.viewedAt))

    private fun SQLiteDatabase.card(title: Title, isUnderWay: Boolean) {
        val card = title.seriesId ?: title.id
        if (isUnderWay) execSQL("INSERT OR REPLACE INTO $cards VALUES(?,?,?)", arrayOf(card, title.id, EmbyJson.encodeToString(title)))
        else delete(cards, "card=? AND id=?", arrayOf(card, title.id))
    }

    fun progress(title: Title, positionMs: Long, durationMs: Long, now: Long) = writableDatabase.whole {
        val state = WatchRules.after(watched(this, title.id), positionMs, durationMs, now)
        keep(title.id, state)
        if (state.positionMs > 0) card(title, true) else if (title.kind == Kind.MOVIE) card(title, false)
    }

    /** `next` is the episode that follows, which takes the series' card. */
    fun played(titles: List<Title>, next: Title?, now: Long) = writableDatabase.whole {
        for (title in titles) keep(title.id, Watched(0, watched(this, title.id).durationMs.takeIf { it > 0 } ?: title.runtimeMs, true, now))
        val last = titles.lastOrNull() ?: return@whole
        delete(cards, "card=?", arrayOf(last.seriesId ?: last.id))
        if (next != null) { card(next, true); keep(next.id, watched(this, next.id).copy(viewedAt = now + 1)) }
    }

    fun unplayed(titles: List<Title>) = writableDatabase.whole {
        for (title in titles) { delete(watched, "id=?", arrayOf(title.id)); card(title, false) }
    }

    /** Whether every episode of a series was seen, which its poster shows. */
    fun setSeriesPlayed(id: String, played: Boolean, now: Long) = writableDatabase.whole {
        if (played) keep(id, Watched(0, 0, true, now)) else delete(watched, "id=?", arrayOf(id))
    }

    fun setFavorite(id: String, favorite: Boolean, now: Long) {
        if (favorite) writableDatabase.execSQL("INSERT OR REPLACE INTO $favorites VALUES(?,?)", arrayOf<Any>(id, now)) else writableDatabase.delete(favorites, "id=?", arrayOf(id))
    }

    fun favorites(open: Boolean): List<Title> = listOf(false, true).flatMap { series ->
        list(series, "SELECT $COLUMNS FROM titles t ${watchedJoin(series)} WHERE t.series=${kind(series)} AND k.id IS NOT NULL${seen(open)} ORDER BY t.sort", emptyArray())
    }

    /** Continue Watching, the last watched first. A card whose title is no longer listed waits: nothing says whether the lock hides it. */
    fun underWay(ofSeries: Boolean, open: Boolean, limit: Int): List<Title> = readableDatabase.rawQuery(
        "SELECT c.title, w.position, w.duration FROM $cards c JOIN titles t ON c.card='${prefix(ofSeries)}'||t.id AND t.series=${kind(ofSeries)}${seen(open)} " +
            "LEFT JOIN $watched w ON w.id=c.id ORDER BY w.viewed DESC LIMIT $limit", null,
    ).use { row ->
        ArrayList<Title>().apply {
            while (row.moveToNext()) {
                val title = runCatching { EmbyJson.decodeFromString<Title>(row.getString(0)) }.getOrNull() ?: continue
                add(title.copy(positionMs = row.getLong(1), runtimeMs = row.getLong(2).takeIf { it > 0 } ?: title.runtimeMs, played = false))
            }
        }
    }

    private companion object {
        const val COLUMNS = "t.id,t.name,t.year,t.rating,t.poster,t.backdrop,COALESCE(w.position,0),COALESCE(w.duration,0),COALESCE(w.played,0),k.id,t.sort,t.hidden"
    }
}
