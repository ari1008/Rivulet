// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.films

/** What is known of one film or episode. A panel keeps none of it, so it stays on this device. */
data class Watched(val positionMs: Long = 0, val durationMs: Long = 0, val isPlayed: Boolean = false, val viewedAt: Long = 0)

/** The same thresholds as on iPhone, iPad and Apple TV. */
object WatchRules {
    private const val STARTED = 0.02
    private const val FINISHED = 0.9

    fun isFinished(positionMs: Long, durationMs: Long) = durationMs > 0 && positionMs >= durationMs * FINISHED

    /** Barely begun is not begun; without a length, any position past a minute is worth keeping. */
    fun hasResumePoint(positionMs: Long, durationMs: Long) =
        if (durationMs <= 0) positionMs > 60_000 else positionMs > durationMs * STARTED && !isFinished(positionMs, durationMs)

    fun after(before: Watched, positionMs: Long, durationMs: Long, now: Long): Watched {
        val length = if (durationMs > 0) durationMs else before.durationMs
        return before.copy(positionMs = if (hasResumePoint(positionMs, durationMs)) positionMs else 0, durationMs = length, viewedAt = now)
    }

    /** The episode a series is at: the one under way, else the one after the last seen, else the first. Null once all are seen. */
    fun <T> next(episodes: List<T>, watched: (T) -> Watched): T? {
        val states = episodes.map(watched)
        val last = states.indices.filter { states[it].viewedAt > 0 }.maxByOrNull { states[it].viewedAt }
        if (last != null && states[last].positionMs > 0) return episodes[last]
        val from = last ?: 0
        return (from until episodes.size).firstOrNull { !states[it].isPlayed }?.let(episodes::get)
            ?: episodes.indices.firstOrNull { !states[it].isPlayed }?.let(episodes::get)
    }
}
