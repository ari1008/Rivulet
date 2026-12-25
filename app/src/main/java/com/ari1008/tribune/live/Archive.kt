// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** How far back a channel can be seen again, and how its provider names a moment of the past. */
data class ChannelArchive(
    val days: Int,
    /** Null for an Xtream panel's own address; else what to fill in, alone or after the live address. */
    val pattern: String? = null,
    val isWhole: Boolean = false,
) {
    fun covers(start: Long, now: Long) = start < now && now - start < days * 86_400_000L

    /** The address that plays [live] from [start] to [stop]. A panel counts in its own [zone]. */
    fun address(live: String, start: Long, stop: Long, now: Long, zone: String?): String? {
        if (pattern == null) return xtream(live, start, stop, zone)
        val filled = filled(pattern, start, stop, now)
        if (isWhole) return filled
        return live + if ('?' in live && filled.startsWith("?")) "&" + filled.drop(1) else filled
    }

    /** What the database keeps. */
    fun saved() = "$days\n${if (isWhole) "w" else "a"}\n${pattern.orEmpty()}"

    companion object {
        /** An M3U list's `catchup`, `catchup-days` and `catchup-source`. */
        fun of(kind: String?, days: String?, source: String?): ChannelArchive? {
            val kept = if (days == null) 1 else days.trim().toIntOrNull() ?: 1
            if (kept <= 0) return null
            return when (kind?.trim()?.lowercase(Locale.ROOT)) {
                "default" -> source?.let { ChannelArchive(kept, it, isWhole = true) }
                "append" -> source?.let { ChannelArchive(kept, it) }
                "shift", "timeshift" -> ChannelArchive(kept, "?utc={utc}&lutc={lutc}")
                "xc" -> ChannelArchive(kept)
                else -> null
            }
        }

        fun read(saved: String?): ChannelArchive? {
            val parts = saved?.split('\n', limit = 3)?.takeIf { it.size == 3 } ?: return null
            return ChannelArchive(parts[0].toIntOrNull() ?: return null, parts[2].ifEmpty { null }, parts[1] == "w")
        }

        /** `<server>/live/<user>/<pass>/<id>.ts` becomes `<server>/timeshift/<user>/<pass>/<minutes>/<start>/<id>.ts`. Lists often leave "live" out. */
        private fun xtream(live: String, start: Long, stop: Long, zone: String?): String? {
            val url = live.toHttpUrlOrNull() ?: return null
            val path = url.encodedPathSegments.filter { it.isNotEmpty() }
            if (path.size < 3) return null
            val (user, password, file) = path.takeLast(3)
            val before = path.dropLast(3).let { if (it.lastOrNull() == "live") it.dropLast(1) else it }
            val at = zone?.let { runCatching { ZoneId.of(it) }.getOrNull() } ?: ZoneOffset.UTC
            val name = DateTimeFormatter.ofPattern("yyyy-MM-dd:HH-mm", Locale.ROOT).format(Instant.ofEpochMilli(start).atZone(at))
            val minutes = (stop - start + 59_999) / 60_000
            return url.newBuilder().encodedPath("/" + (before + listOf("timeshift", user, password, "$minutes", name, file)).joinToString("/")).build().toString()
        }

        /** Players agree on these names, with or without a "$" before the brace. */
        private fun filled(pattern: String, start: Long, stop: Long, now: Long): String {
            val at = Instant.ofEpochMilli(start).atZone(ZoneOffset.UTC)
            fun two(n: Int) = "%02d".format(Locale.ROOT, n)
            val values = mapOf(
                "utc" to start / 1000, "start" to start / 1000, "utcend" to stop / 1000, "end" to stop / 1000, "lutc" to now / 1000, "now" to now / 1000, "timestamp" to now / 1000,
                "duration" to (stop - start) / 1000, "offset" to (now - start) / 1000,
                "Y" to "%04d".format(Locale.ROOT, at.year), "m" to two(at.monthValue), "d" to two(at.dayOfMonth), "H" to two(at.hour), "M" to two(at.minute), "S" to two(at.second),
            )
            return values.entries.fold(pattern) { text, (name, value) -> text.replace("\${$name}", "$value").replace("{$name}", "$value") }
        }
    }
}

/** Something a channel showed and still keeps. Its address holds the login: it is made to play, and never kept. */
class Replay(val channel: Channel, val title: String, val start: Long, val stop: Long, private val live: String, private val zone: String?) {
    val lengthMs get() = stop - start

    /**
     * The archive opened [offset] in. Providers serve one from its start only, and name that start to the minute, so a
     * jump opens it again at the minute before. Gives where it really opens.
     */
    fun opened(offset: Long, now: Long): Pair<String, Long>? {
        val archive = channel.archive ?: return null
        val end = minOf(stop, maxOf(now, start + 60_000))
        val wanted = start + offset.coerceIn(0, (end - start - 60_000).coerceAtLeast(0))
        val minute = maxOf(start, wanted / 60_000 * 60_000)
        return archive.address(live, minute, end, now, zone)?.let { it to minute - start }
    }

    /** Where to open again for a jump. Its minute may be the one already playing, and a jump ahead must not go back. */
    fun reopening(target: Long, position: Long, now: Long): Long? {
        if (target <= position) return target
        return listOf(target, target + 60_000).firstOrNull { (opened(it, now)?.second ?: 0) > position }
    }
}

/** Names a replay where a title's id is expected. It says which programme, never where it is read. */
data class ReplayId(val channel: String, val start: Long, val stop: Long, val title: String) {
    override fun toString() = "$MARK$start:$stop:${channel.length}:$channel$title"

    companion object {
        private const val MARK = "again:"
        fun isOne(id: String) = id.startsWith(MARK)
        fun read(id: String): ReplayId? {
            if (!isOne(id)) return null
            val parts = id.removePrefix(MARK).split(':', limit = 4)
            val length = parts.getOrNull(2)?.toIntOrNull() ?: return null
            val rest = parts.getOrNull(3)?.takeIf { it.length >= length } ?: return null
            return ReplayId(rest.take(length), parts[0].toLongOrNull() ?: return null, parts[1].toLongOrNull() ?: return null, rest.drop(length))
        }
    }
}

/** Whether what a channel showed, or began to show, can be seen from its start. */
fun Channel.keeps(programme: Programme, now: Long) = archive?.covers(programme.start, now) == true
