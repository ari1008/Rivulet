// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.database.sqlite.SQLiteStatement

/** The last channel list and guide, on the device: a launch shows them at once, and a guide of any size stays out of memory. */
class LiveDatabase(context: Context) : SQLiteOpenHelper(context, "live.db", null, 2) {
    init { setWriteAheadLoggingEnabled(true) }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE channels(place INTEGER PRIMARY KEY, id TEXT, name TEXT, logo TEXT, folder TEXT, number INTEGER, names TEXT, url TEXT, headers TEXT, guide INTEGER, adult INTEGER)")
        db.execSQL("CREATE TABLE programmes(guide INTEGER, start INTEGER, stop INTEGER, title TEXT, subtitle TEXT, about TEXT, category TEXT, picture TEXT)")
        db.execSQL("CREATE INDEX byTime ON programmes(guide, start)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        db.execSQL("DROP TABLE channels"); db.execSQL("DROP TABLE programmes"); onCreate(db)
    }

    private inline fun SQLiteDatabase.whole(work: SQLiteDatabase.() -> Unit) {
        beginTransactionNonExclusive()
        try { work(); setTransactionSuccessful() } finally { endTransaction() }
    }

    private fun SQLiteStatement.text(at: Int, value: String?) = if (value == null) bindNull(at) else bindString(at, value)

    fun clear() = writableDatabase.whole { delete("channels", null, null); delete("programmes", null, null) }

    fun save(channels: List<Channel>) = writableDatabase.whole {
        delete("channels", null, null)
        val row = compileStatement("INSERT INTO channels VALUES(?,?,?,?,?,?,?,?,?,?,?)")
        channels.forEachIndexed { i, c ->
            row.bindLong(1, i.toLong()); row.bindString(2, c.id); row.bindString(3, c.name); row.text(4, c.logo); row.text(5, c.group)
            if (c.number == null) row.bindNull(6) else row.bindLong(6, c.number.toLong())
            row.bindString(7, c.guideNames.joinToString("\n")); row.text(8, c.url)
            row.text(9, c.headers.entries.joinToString("\n") { "${it.key}\t${it.value}" }.ifEmpty { null }); row.bindLong(10, c.guideId.toLong()); row.bindLong(11, if (c.isAdult) 1 else 0)
            row.executeInsert()
        }
        row.close()
    }

    fun channels(): List<Channel> = readableDatabase.rawQuery("SELECT id,name,logo,folder,number,names,url,headers,guide,adult FROM channels ORDER BY place", null).use { row ->
        // One text for each folder, not one for each channel.
        val folders = HashMap<String, String>()
        ArrayList<Channel>(row.count).apply {
            while (row.moveToNext()) add(Channel(
                row.getString(0), row.getString(1), row.getString(2), row.getString(3)?.let { folders.getOrPut(it) { it } }, if (row.isNull(4)) null else row.getInt(4),
                row.getString(5).split('\n'), row.getString(6),
                row.getString(7)?.split('\n')?.associate { it.substringBefore('\t') to it.substringAfter('\t') }.orEmpty(), row.getInt(9) == 1,
            ).apply { guideId = row.getInt(8) })
        }
    }

    /** Replaces the guide in one go: until it is whole, the pages keep reading the old one. */
    fun replaceGuide(channels: () -> List<Channel>, fill: (add: (Int, Programme) -> Unit) -> Unit) = writableDatabase.whole {
        delete("programmes", null, null)
        val row = compileStatement("INSERT INTO programmes VALUES(?,?,?,?,?,?,?,?)")
        fill { guide, p ->
            row.bindLong(1, guide.toLong()); row.bindLong(2, p.start); row.bindLong(3, p.stop); row.bindString(4, p.title)
            row.text(5, p.subtitle); row.text(6, p.about?.take(600)); row.text(7, p.category); row.text(8, p.picture)
            row.executeInsert()
        }
        row.close()
        val link = compileStatement("UPDATE channels SET guide=? WHERE place=?")
        channels().forEachIndexed { i, c -> link.bindLong(1, c.guideId.toLong()); link.bindLong(2, i.toLong()); link.executeUpdateDelete() }
        link.close()
    }

    fun programmes(guide: Int, from: Long): List<Programme> = readableDatabase.rawQuery(
        "SELECT start,stop,title,subtitle,about,category,picture FROM programmes WHERE guide=? AND stop>? ORDER BY start LIMIT 400", arrayOf("$guide", "$from"),
    ).use { row -> ArrayList<Programme>(row.count).apply { while (row.moveToNext()) add(programme(row)) } }

    private fun programme(row: Cursor) = Programme(row.getLong(0), row.getLong(1), row.getString(2), row.getString(3), row.getString(4), row.getString(5), row.getString(6))
}
