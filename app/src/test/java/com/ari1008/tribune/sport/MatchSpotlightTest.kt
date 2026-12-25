// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import com.ari1008.tribune.sport.EventState.*
import org.junit.Assert.*
import org.junit.Test

class MatchSpotlightTest {
    private val now = 1_790_000_000_000L
    private val hour = 3_600_000L
    private fun event(id: String, state: EventState, hours: Int, isRace: Boolean = false) = SportEvent(id, "nba", start = now + hours * hour, state = state, isRace = isRace)
    private fun pick(vararg events: SportEvent) = MatchSpotlight.pick(events.toList(), now)?.id
    private fun wait(vararg events: SportEvent) = MatchSpotlight.nextLook(events.toList(), now)

    @Test fun `the match being played wins`() = assertEquals("live", pick(event("next", SCHEDULED, 2), event("live", LIVE, -1), event("last", FINISHED, -5)))
    @Test fun `a fresh result stays then the next match comes`() {
        assertEquals("last", pick(event("last", FINISHED, -5), event("next", SCHEDULED, 48)))
        assertEquals("next", pick(event("last", FINISHED, -20), event("later", SCHEDULED, 90), event("next", SCHEDULED, 48)))
    }
    @Test fun `out of season the last result is left`() {
        assertEquals("last", pick(event("old", FINISHED, -900), event("last", FINISHED, -400), event("off", POSTPONED, 4)))
        assertNull(pick(event("race", LIVE, 0, isRace = true)))
    }
    @Test fun `live comes first and a match between two followed teams shows once`() {
        val live = event("live", LIVE, -2); val soon = event("soon", SCHEDULED, 1); val far = event("far", SCHEDULED, 50)
        assertEquals(listOf("live", "soon", "far"), MatchSpotlight.ordered(listOf(far, soon, live, soon), now).map { it.id })
    }
    @Test fun `looks go to the matches being played`() {
        assertEquals(600_000, wait(event("live", LIVE, -1), event("far", SCHEDULED, 50)))
        assertEquals(hour + 60_000, wait(event("soon", SCHEDULED, 1)))
        assertEquals(6 * hour, wait(event("far", SCHEDULED, 50)))
        assertEquals(6 * hour, wait())
    }
}
