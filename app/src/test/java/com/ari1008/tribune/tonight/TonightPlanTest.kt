// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.tonight

import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.sport.EventState
import com.ari1008.tribune.sport.Follows
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportTeam
import java.time.LocalDateTime
import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

class TonightPlanTest {
    private val zone = ZoneId.of("Europe/Paris")
    private fun at(day: Int, hour: Int, minute: Int = 0) = LocalDateTime.of(2026, 12, day, hour, minute).atZone(zone).toInstant().toEpochMilli()
    private fun event(id: String, state: EventState, start: Long) = SportEvent(id, "ligue-1", id, start = start, state = state)
    private fun title(id: String, kind: Kind = Kind.MOVIE, series: String? = null, minutes: Long = 0, played: Boolean = false, offset: Long = 0) =
        Title(id, kind, id, seriesId = series, runtimeMs = minutes * 60_000, positionMs = offset * 60_000, played = played)

    @Test fun `the evening runs past midnight`() {
        for (now in listOf(at(22, 9), at(22, 21), at(23, 1))) assertEquals(TonightPlan.Evening(at(22, 17), at(23, 5)), TonightPlan.evening(now, zone))
    }
    @Test fun `my teams first, and the afternoon left out`() {
        val events = listOf(
            event("live", EventState.LIVE, at(22, 16)), event("late", EventState.SCHEDULED, at(22, 23)), event("mine", EventState.SCHEDULED, at(22, 21)),
            event("noon", EventState.FINISHED, at(22, 12)), event("off", EventState.POSTPONED, at(22, 21)), event("tomorrow", EventState.SCHEDULED, at(23, 21)),
        )
        assertEquals(listOf("mine", "live", "late"), TonightPlan.matches(events, TonightPlan.evening(at(22, 20), zone)) { it.id == "mine" }.map { it.id })
    }
    @Test fun `a followed club's cups are searched`() {
        val found = TonightPlan.competitions(Follows(listOf(SportTeam("1", "ligue-1", "A", "A")), listOf("nba"))).map { it.id }
        assertTrue(found.containsAll(listOf("ligue-1", "champions-league", "nba")))
        assertFalse("euroleague" in found)
        assertTrue(TonightPlan.competitions(Follows()).isEmpty())
    }
    @Test fun `one episode for each series`() = assertEquals(
        listOf("a1", "b1"), TonightPlan.episodes(listOf(title("m"), title("a1", Kind.EPISODE, "a"), title("a2", Kind.EPISODE, "a"), title("b1", Kind.EPISODE, "b"))).map { it.id },
    )
    @Test fun `films keep their order all evening, those kept first`() {
        val others = (0 until 20).map { title("o$it") } + title("w") + title("e", Kind.EPISODE)
        fun order(day: Int) = TonightPlan.films(listOf(title("w"), title("seen", played = true)), others, TonightPlan.evening(at(day, 20), zone)).map { it.id }
        assertEquals(order(22), order(22))
        assertNotEquals(order(22), order(23))
        assertEquals("w", order(22).first())
        assertEquals(21, order(22).size)
    }
    @Test fun `a film that fits before the match`() {
        val now = at(22, 19)
        val matches = listOf(event("m", EventState.SCHEDULED, at(22, 21)), event("n", EventState.SCHEDULED, at(22, 22)))
        fun after(film: Title) = TonightPlan.end(film, now)?.let { TonightPlan.matchAfter(it, now, matches)?.id }
        assertEquals("m", after(title("short", minutes = 100)))
        assertNull(after(title("long", minutes = 150)))
        assertEquals("m", after(title("started", minutes = 150, offset = 60)))
        assertNull(TonightPlan.end(title("unknown"), now))
    }
}
