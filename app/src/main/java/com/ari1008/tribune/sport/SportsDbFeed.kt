// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import com.ari1008.tribune.R
import kotlinx.serialization.Serializable
import java.time.Instant
import java.time.ZoneId

/** TheSportsDB, for the leagues ESPN leaves out. Its public key is rationed, so little is asked and it is kept for hours. */
class SportsDbFeed(private val http: SportsHttp) : SportsFeed {
    override suspend fun events(competition: Competition, from: Long, until: Long): List<SportEvent> =
        (if (competition.sport == Sport.MOTORSPORT) calendar(competition) else roundsAroundToday(competition)).filter { it.start in from until until }

    /** A championship's season is short enough to come whole. */
    private suspend fun calendar(competition: Competition): List<SportEvent> {
        val year = Instant.now().atZone(ZoneId.systemDefault()).year
        return listOf(year, year + 1).flatMap { get("eventsseason.php?id=${id(competition)}&s=$it", competition) }
    }

    private suspend fun roundsAroundToday(competition: Competition): List<SportEvent> {
        val id = id(competition)
        val coming = answer("eventsnextleague.php?id=$id").events.orEmpty().firstOrNull() ?: return emptyList()
        val round = coming.intRound?.toIntOrNull() ?: return emptyList()
        val season = coming.strSeason ?: return emptyList()
        return listOf(round, round - 1, round + 1).filter { it > 0 }.flatMap { get("eventsround.php?id=$id&r=$it&s=$season", competition) }.sortedBy { it.start }
    }

    private suspend fun get(path: String, competition: Competition): List<SportEvent> {
        val now = System.currentTimeMillis()
        return answer(path).events.orEmpty().mapNotNull { event(it, competition, now) }
    }
    private suspend fun answer(path: String) = http.json("https://www.thesportsdb.com/api/v1/json/123/$path", Answer.serializer(), 3 * 3_600_000L, spacing = 2_500)
    private fun id(competition: Competition) = (competition.source as SportSource.SportsDb).league

    companion object {
        private val OVER = setOf("FT", "AOT", "AET", "Match Finished")
        /** "Paris Saint-Germain Handball" is "Paris Saint-Germain" among handball teams. */
        private val OWN_SPORT = Regex("\\s+(handball|basket(-?ball)?|HB)$", RegexOption.IGNORE_CASE)

        fun event(event: Event, competition: Competition, now: Long): SportEvent? {
            val start = sportDate(event.strTimestamp?.let { if (it.endsWith("Z")) it else it + "Z" }) ?: return null
            val isRace = competition.sport == Sport.MOTORSPORT
            val length = if (isRace) 6 * 3_600_000L else 2 * 3_600_000L
            val hasTime = event.strTime != null && event.strTime != "00:00:00"
            val state = when {
                event.strPostponed == "yes" -> EventState.POSTPONED
                event.intHomeScore != null || event.strStatus in OVER -> EventState.FINISHED
                hasTime && now >= start && now < start + length -> EventState.LIVE
                now >= start + if (hasTime) length else DAY -> EventState.FINISHED
                else -> EventState.SCHEDULED
            }
            fun side(id: String?, name: String?, badge: String?, score: String?, other: String?): SportEvent.Side? {
                if (id == null || name == null) return null
                return SportEvent.Side(SportTeam("sportsdb/$id", competition.id, name, name.replace(OWN_SPORT, ""), badge), score, (score?.toIntOrNull() ?: 0) > (other?.toIntOrNull() ?: 0))
            }
            val sides = if (isRace) emptyList() else listOfNotNull(
                side(event.idHomeTeam, event.strHomeTeam, event.strHomeTeamBadge, event.intHomeScore, event.intAwayScore),
                side(event.idAwayTeam, event.strAwayTeam, event.strAwayTeamBadge, event.intAwayScore, event.intHomeScore),
            )
            if (!isRace && sides.size != 2) return null
            return SportEvent(
                "sportsdb/${event.idEvent}", competition.id, if (isRace) event.strEvent else null, if (isRace) null else event.intRound?.toIntOrNull()?.let { Label(id = R.string.sport_round, number = it) },
                start, hasTime, state, null, sides, isRace,
            )
        }
    }

    @Serializable class Answer(@Serializable(LenientList::class) val events: List<Event>? = null)
    @Serializable class Event(
        val idEvent: String, val strEvent: String? = null, val strTimestamp: String? = null, val strTime: String? = null, val strSeason: String? = null, val intRound: String? = null,
        val strStatus: String? = null, val strPostponed: String? = null, val idHomeTeam: String? = null, val idAwayTeam: String? = null, val strHomeTeam: String? = null, val strAwayTeam: String? = null,
        val strHomeTeamBadge: String? = null, val strAwayTeamBadge: String? = null, val intHomeScore: String? = null, val intAwayScore: String? = null,
    )
}
