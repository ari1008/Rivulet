// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

/** Which of a team's matches to show outside the app, and when to look again. */
object MatchSpotlight {
    private const val HOUR = 3_600_000L
    /** A result stays up this long after the start, before the next match takes its place. */
    private const val RESULT_STAYS = 12 * HOUR

    /** The match being played, else the one just over, else the next one, else the last one. */
    fun pick(events: List<SportEvent>, now: Long): SportEvent? {
        val matches = events.filter { !it.isRace && it.state != EventState.POSTPONED }.sortedBy { it.start }
        return matches.firstOrNull { it.isLive }
            ?: matches.lastOrNull { it.state == EventState.FINISHED && now - it.start < RESULT_STAYS }
            // A source can be late to say a match has begun.
            ?: matches.firstOrNull { it.state == EventState.SCHEDULED && it.start > now - 3 * HOUR }
            ?: matches.lastOrNull { it.state == EventState.FINISHED }
    }

    /** Live matches first, then the nearest in time; each match once, though two followed teams play it. */
    fun ordered(picks: List<SportEvent>, now: Long): List<SportEvent> =
        picks.distinctBy { it.id }.sortedWith(compareBy({ !it.isLive }, { kotlin.math.abs(it.start - now) }))

    /** How long to wait: a widget may not ask often, so its looks go to the matches being played. */
    fun nextLook(events: List<SportEvent>, now: Long): Long = events.minOfOrNull { event ->
        when (event.state) {
            EventState.LIVE -> HOUR / 6
            EventState.SCHEDULED -> (event.start - now + 60_000).coerceIn(HOUR / 12, 6 * HOUR)
            EventState.FINISHED, EventState.POSTPONED -> 3 * HOUR
        }
    } ?: (6 * HOUR)
}
