// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.database.sqlite.SQLiteStatement

/** The last channel list and guide, on the device: a launch shows them at once, and a guide of any size stays out of memory. */
class LiveDatabase(context: Context, name: String = "live.db") : SQLiteOpenHelper(context, name, null, 3) {
    init { setWriteAheadLoggingEnabled(true) }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE channels(place INTEGER PRIMARY KEY, id TEXT, name TEXT, logo TEXT, folder TEXT, number INTEGER, names TEXT, url TEXT, headers TEXT, adult INTEGER, archive TEXT)")
        // Several guides are kept side by side. Each has its own million of numbers.
        db.execSQL("CREATE TABLE links(guide INTEGER, channel TEXT)")
        db.execSQL("CREATE TABLE programmes(guide INTEGER, start INTEGER, stop INTEGER, title TEXT, subtitle TEXT, about TEXT, category TEXT, picture TEXT)")
        db.execSQL("CREATE INDEX byTime ON programmes(guide, start)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        for (table in listOf("channels", "links", "programmes")) db.execSQL("DROP TABLE IF EXISTS $table")
        onCreate(db)
    }

    private inline fun SQLiteDatabase.whole(work: SQLiteDatabase.() -> Unit) {
        beginTransactionNonExclusive()
        try { work(); setTransactionSuccessful() } finally { endTransaction() }
    }

    private fun SQLiteStatement.text(at: Int, value: String?) = if (value == null) bindNull(at) else bindString(at, value)

    fun clear() = writableDatabase.whole { delete("channels", null, null); delete("programmes", null, null); delete("links", null, null) }

    fun save(channels: List<Channel>) = writableDatabase.whole {
        delete("channels", null, null)
        val row = compileStatement("INSERT INTO channels VALUES(?,?,?,?,?,?,?,?,?,?,?)")
        channels.forEachIndexed { i, c ->
            row.bindLong(1, i.toLong()); row.bindString(2, c.id); row.bindString(3, c.provided); row.text(4, c.logo); row.text(5, c.group)
            if (c.number == null) row.bindNull(6) else row.bindLong(6, c.number.toLong())
            row.bindString(7, c.guideNames.joinToString("\n")); row.text(8, c.url)
            row.text(9, c.headers.entries.joinToString("\n") { "${it.key}\t${it.value}" }.ifEmpty { null }); row.bindLong(10, if (c.isAdult) 1 else 0); row.text(11, c.archive?.saved())
            row.executeInsert()
        }
        row.close()
    }

    fun channels(): List<Channel> = readableDatabase.rawQuery("SELECT id,name,logo,folder,number,names,url,headers,adult,archive FROM channels ORDER BY place", null).use { row ->
        // One text for each folder, not one for each channel.
        val folders = HashMap<String, String>()
        ArrayList<Channel>(row.count).apply {
            while (row.moveToNext()) add(Channel(
                row.getString(0), row.getString(1), row.getString(2), row.getString(3)?.let { folders.getOrPut(it) { it } }, if (row.isNull(4)) null else row.getInt(4),
                row.getString(5).split('\n'), row.getString(6),
                row.getString(7)?.split('\n')?.associate { it.substringBefore('\t') to it.substringAfter('\t') }.orEmpty(), row.getInt(8) == 1, ChannelArchive.read(row.getString(9)),
            ))
        }
    }

    /** Replaces one guide in one go: until it is whole, the pages keep reading the old one. [fill] gives each channel its number in it. */
    fun replaceGuide(slot: Int, fill: (add: (Int, Programme) -> Unit) -> Map<String, Int>): Map<String, Int> {
        var links = emptyMap<String, Int>()
        writableDatabase.whole {
            empty(slot)
            val row = compileStatement("INSERT INTO programmes VALUES(?,?,?,?,?,?,?,?)")
            links = fill { guide, p ->
                row.bindLong(1, guide.toLong()); row.bindLong(2, p.start); row.bindLong(3, p.stop); row.bindString(4, p.title)
                row.text(5, p.subtitle); row.text(6, p.about?.take(600)); row.text(7, p.category); row.text(8, p.picture)
                row.executeInsert()
            }
            row.close()
            val link = compileStatement("INSERT INTO links VALUES(?,?)")
            for ((channel, guide) in links) { link.bindLong(1, guide.toLong()); link.bindString(2, channel); link.executeInsert() }
            link.close()
        }
        return links
    }

    private fun SQLiteDatabase.empty(slot: Int) {
        for (table in listOf("programmes", "links")) delete(table, "guide>=? AND guide<?", arrayOf("${slot * SLOT}", "${(slot + 1) * SLOT}"))
    }
    fun removeGuide(slot: Int) = writableDatabase.whole { empty(slot) }

    /** By guide, then by channel. */
    fun links(): Map<Int, Map<String, Int>> = readableDatabase.rawQuery("SELECT guide,channel FROM links", null).use { row ->
        HashMap<Int, HashMap<String, Int>>().apply { while (row.moveToNext()) { val guide = row.getInt(0); getOrPut(guide / SLOT) { HashMap() }[row.getString(1)] = guide } }
    }

    /** The channels of one guide that need no other: next to no hole from [from] to [until], and words about most programmes. */
    fun complete(slot: Int, from: Long, until: Long): Set<Int> = readableDatabase.rawQuery(
        "SELECT guide,SUM(MIN(stop,CAST(?2 AS INTEGER))-MAX(start,CAST(?1 AS INTEGER))),COUNT(about),COUNT(*),COUNT(DISTINCT title) FROM programmes WHERE guide>=${slot * SLOT} AND guide<${(slot + 1) * SLOT} AND stop>CAST(?1 AS INTEGER) AND start<CAST(?2 AS INTEGER) GROUP BY guide",
        arrayOf("$from", "$until"),
    ).use { row -> HashSet<Int>().apply { while (row.moveToNext()) if (row.getLong(1) >= until - from - 1_800_000 && row.getInt(2) * 2 >= row.getInt(3) && row.getInt(4) > 1) add(row.getInt(0)) } }

    fun programmes(guide: Int, from: Long): List<Programme> = readableDatabase.rawQuery(
        "SELECT start,stop,title,subtitle,about,category,picture FROM programmes WHERE guide=? AND stop>? ORDER BY start LIMIT 800", arrayOf("$guide", "$from"),
    ).use { row -> ArrayList<Programme>(row.count).apply { while (row.moveToNext()) add(programme(row)) } }

    /** What several channels of the guides show between two times. No programme worth finding lasts more than twelve hours. */
    fun airings(guides: List<Int>, from: Long, until: Long, each: (Int, Programme) -> Unit) = readableDatabase.rawQuery(
        "SELECT start,stop,title,subtitle,about,category,picture,guide FROM programmes WHERE guide IN (${guides.joinToString(",")}) AND start>? AND start<? AND stop>?", arrayOf("${from - 12 * 3_600_000L}", "$until", "$from"),
    ).use { row -> while (row.moveToNext()) each(row.getInt(7), programme(row)) }

    private fun programme(row: Cursor) = Programme(row.getLong(0), row.getLong(1), row.getString(2), row.getString(3), row.getString(4), row.getString(5), row.getString(6))

    companion object { const val SLOT = 1_000_000 }
}
