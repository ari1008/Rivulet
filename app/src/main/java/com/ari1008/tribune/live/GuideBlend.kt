// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

/** Makes one channel's programmes out of two guides: the first is kept, the second fills its holes. */
object GuideBlend {
    /** Shorter gaps are the slack between two programmes. */
    private const val HOLE = 10 * 60_000L
    /** Two guides round the same programme differently. */
    private const val SAME = 10 * 60_000L

    /** Both are sorted by start. */
    fun blend(first: List<Programme>, second: List<Programme>, channel: Channel): List<Programme> {
        if (second.isEmpty()) return first
        val name = folded(ChannelName.title(channel.provided))
        // The blocks a panel fills an unknown channel with: "No information", or the channel's own name all day.
        val kept = first.filterNot { val title = folded(it.title); title.isEmpty() || title == name || title in STAND_INS }
        if (kept.isEmpty()) return second
        return (described(kept, second) + fillers(second, kept)).sortedBy { it.start }
    }

    private fun fillers(from: List<Programme>, around: List<Programme>): List<Programme> {
        val found = ArrayList<Programme>()
        fun add(p: Programme, start: Long, stop: Long) {
            if (start == p.start && stop == p.stop) found += p else if (stop - start >= HOLE) found += p.copy(start = start, stop = stop)
        }
        var next = 0
        for (p in from) {
            while (next < around.size && around[next].stop <= p.start) next++
            var free = p.start
            var i = next
            while (i < around.size && around[i].start < p.stop) { add(p, free, around[i].start); free = maxOf(free, around[i].stop); i++ }
            add(p, free, p.stop)
        }
        return found
    }

    /** A bare title takes the other guide's entry for the same hours. Its hours stay: they fit those around it. */
    private fun described(kept: List<Programme>, by: List<Programme>): List<Programme> {
        var next = 0
        return kept.map { p ->
            while (next < by.size && by[next].start < p.start - SAME) next++
            if (p.about != null) return@map p
            var i = next
            while (i < by.size && by[i].start <= p.start + SAME) {
                val other = by[i++]
                if (other.about != null && kotlin.math.abs(other.stop - p.stop) <= SAME) return@map other.copy(start = p.start, stop = p.stop)
            }
            p
        }
    }

    private val APART = Regex("[^\\p{L}\\p{N}]+")
    private fun folded(text: String) = APART.replace(plain(text), " ").trim()

    private val STAND_INS = setOf(
        "no information", "no information available", "no info", "no data", "no epg", "no epg available", "epg not available", "no programme information", "no program information",
        "no programme", "no program", "to be announced", "tba", "n a", "unknown",
        "pas d information", "pas d informations", "aucune information", "aucune information disponible", "aucun programme", "programme non disponible", "programme inconnu", "information non disponible",
        "sin informacion", "sin programacion", "programacion no disponible", "sem informacao", "sem programacao", "programacao nao disponivel",
    )
}
