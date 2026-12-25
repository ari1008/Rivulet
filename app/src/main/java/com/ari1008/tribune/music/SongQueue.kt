// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.music

import com.ari1008.tribune.data.Song
import kotlin.random.Random

/** A song in the queue. The same song can be there twice, so each has a number of its own. */
data class Queued(val key: Int, val song: Song)

/** What plays, what played before and what comes next. [order] is how it stood before it was shuffled. */
data class SongQueue(val songs: List<Queued> = emptyList(), val index: Int = 0, private val order: List<Int>? = null, private val nextKey: Int = 0) {
    val current: Queued? get() = songs.getOrNull(index)
    val upcoming: List<Queued> get() = songs.drop(index + 1)
    val isShuffled get() = order != null

    fun at(key: Int): SongQueue = songs.indexOfFirst { it.key == key }.let { if (it < 0) this else copy(index = it) }

    /** Only what is still to come: what played stays as it was heard. */
    fun shuffled(random: Random = Random): SongQueue =
        if (isShuffled) this else copy(songs = songs.take(index + 1) + upcoming.shuffled(random), order = songs.map { it.key })

    fun inOrder(): SongQueue {
        val order = order ?: return this
        val byKey = songs.associateBy { it.key }
        return copy(songs = order.mapNotNull(byKey::get), order = null).at(current?.key ?: -1)
    }

    fun add(more: List<Song>, next: Boolean): SongQueue {
        if (songs.isEmpty()) return start(more)
        val new = more.mapIndexed { i, song -> Queued(nextKey + i, song) }
        val place = if (next) index + 1 else songs.size
        // Once back in order, they still follow the song they were put after.
        val kept = order?.let { all -> val after = if (next) all.indexOf(current?.key) + 1 else all.size; all.take(after) + new.map { it.key } + all.drop(after) }
        return copy(songs = songs.take(place) + new + songs.drop(place), order = kept, nextKey = nextKey + more.size)
    }

    /** What plays is never removed: it is skipped instead. */
    fun remove(key: Int): SongQueue {
        val place = songs.indexOfFirst { it.key == key }
        if (place < 0 || place == index) return this
        return copy(songs = songs.filter { it.key != key }, index = if (place < index) index - 1 else index, order = order?.minus(key))
    }

    /** Among what is still to come. */
    fun move(key: Int, by: Int): SongQueue {
        val from = songs.indexOfFirst { it.key == key }
        val to = from + by
        if (from <= index || to <= index || to >= songs.size) return this
        return copy(songs = songs.toMutableList().apply { add(to, removeAt(from)) })
    }

    fun edit(song: Song): SongQueue = copy(songs = songs.map { if (it.song.id == song.id) it.copy(song = song) else it })

    companion object {
        fun start(songs: List<Song>, at: Int = 0) = SongQueue(songs.mapIndexed(::Queued), at.coerceIn(0, (songs.size - 1).coerceAtLeast(0)), nextKey = songs.size)
        /** Any of them first. */
        fun startShuffled(songs: List<Song>, random: Random = Random): SongQueue {
            if (songs.isEmpty()) return SongQueue()
            val all = songs.mapIndexed(::Queued)
            return SongQueue(all.shuffled(random), 0, all.map { it.key }, songs.size)
        }
        /** The line being sung at [positionMs], or -1 before the first. */
        fun line(lines: List<com.ari1008.tribune.data.LyricLine>, positionMs: Long): Int = lines.indexOfLast { it.atMs <= positionMs + 250 }
    }
}
