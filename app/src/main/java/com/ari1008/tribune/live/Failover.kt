// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import kotlin.math.abs

/** How the other copies of a station take over from the one that stops. Each is tried once, so a station down everywhere ends in the usual failure and not in a loop. */
class ChannelFailover {
    enum class Cut {
        STOPPED,
        /** Too heavy or too slow to watch: a lighter copy is the better bet. */
        TOO_SLOW,
        /** No free connection: the other copies would be refused too. */
        BUSY,
    }

    private val tried = HashSet<String>()
    val copiesLeft: Int get() = tried.size

    /** The closest copy not tried yet. */
    fun next(after: Channel, cut: Cut, copies: List<Channel>): Channel? {
        tried += after.id
        return if (cut == Cut.BUSY) null else ranked(copies, after, cut).firstOrNull { it.id !in tried }
    }

    /** The viewer chose a channel, or the picture has held: every copy may be tried again. */
    fun reset() = tried.clear()

    companion object {
        /** The nearest quality first, the better of two as near, then another folder: a provider often loses a whole folder at once. */
        fun ranked(copies: List<Channel>, after: Channel, cut: Cut): List<Channel> {
            fun same(copy: Channel) = if (copy.group == after.group) 1 else 0
            if (cut == Cut.TOO_SLOW) {
                // A name with no quality is taken for HD, the usual one.
                fun weight(c: Channel) = (ChannelName(c.provided).quality ?: Quality.HD).ordinal
                val quality = weight(after)
                return copies.map { it to weight(it) }.sortedWith(compareBy({ if (it.second < quality) 0 else if (it.second == quality) 1 else 2 }, { abs(it.second - quality) }, { same(it.first) })).map { it.first }
            }
            fun rank(c: Channel) = ChannelName(c.provided).quality?.ordinal ?: -1
            val quality = rank(after)
            return copies.map { it to rank(it) }.sortedWith(compareBy({ abs(it.second - quality) }, { if (it.second < quality) 1 else 0 }, { same(it.first) })).map { it.first }
        }
    }
}

/** Tells a stream worth leaving from one that is only catching its breath, from regular looks at the player. */
class StreamWatch(copiesLeft: Int = 0) {
    enum class Verdict {
        /** It may still run, but not well enough to watch: no first picture, a long wait, or one break after another. */
        TOO_SLOW,
        STEADY,
    }

    // Longer for each copy already left, so that a provider slow everywhere gets to start one of them.
    private val startLimit = minOf(25_000L, 8_000L + 5_000L * copiesLeft)
    private var hasPlayed = false
    private var hasTold = false
    private var waited = 0L
    private var breaks = 0L
    private var played = 0L
    private var last: Long? = null

    fun look(isPlaying: Boolean, isPaused: Boolean, now: Long): Verdict? {
        // Time the app spent asleep is not time the stream spent stalled.
        val step = (now - (last ?: now)).coerceIn(0, 2_000)
        last = now
        if (isPaused) { waited = 0; return null }
        if (isPlaying) {
            hasPlayed = true; waited = 0; hasTold = false
            breaks = (breaks - step / 10).coerceAtLeast(0)
            val before = played
            played += step
            return if (before < STEADY_MS && played >= STEADY_MS) Verdict.STEADY else null
        }
        played = 0
        if (hasPlayed) breaks += step else waited += step
        if (hasTold || if (hasPlayed) breaks < BREAKS_MS else waited < startLimit) return null
        hasTold = true; breaks = 0
        return Verdict.TOO_SLOW
    }

    private companion object { const val BREAKS_MS = 6_000L; const val STEADY_MS = 60_000L }
}
