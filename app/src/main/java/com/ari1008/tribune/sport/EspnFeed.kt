// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import com.ari1008.tribune.R
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDate
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

internal const val DAY = 86_400_000L
private const val SITE = "https://site.api.espn.com/apis"

/** "2026-12-22T19:45Z", with or without seconds. */
internal fun sportDate(text: String?): Long? = try { text?.let { OffsetDateTime.parse(it).toInstant().toEpochMilli() } } catch (_: DateTimeException) { null }

/** ESPN's public scoreboards: no key, live scores, most of what is followed here. */
class EspnFeed(private val http: SportsHttp) : SportsFeed {
    override suspend fun events(competition: Competition, from: Long, until: Long): List<SportEvent> {
        val path = path(competition)
        val isNow = System.currentTimeMillis() in from until until
        val months = competition.sport == Sport.FOOTBALL || competition.sport == Sport.RUGBY || competition.sport == Sport.MOTORSPORT
        return coroutineScope {
            dates(from, until, months).map { dates ->
                async { http.json("$SITE/site/v2/sports/$path/scoreboard?dates=$dates&limit=500", Espn.Board.serializer(), if (isNow) 25_000 else 1_800_000).events.flatMap { events(it, competition) } }
            }.awaitAll().flatten().associateBy { it.id }.values.sortedWith(compareBy({ it.start }, { it.id }))
        }
    }

    override suspend fun teams(competition: Competition): List<SportTeam> =
        http.json("$SITE/site/v2/sports/${path(competition)}/teams?limit=400", Espn.TeamList.serializer(), DAY).sports.firstOrNull()?.leagues?.firstOrNull()?.teams?.map { team(it.team, competition) }.orEmpty()

    override suspend fun schedule(team: SportTeam, competition: Competition): List<SportEvent> {
        // Rugby has no team schedule.
        if (competition.sport == Sport.RUGBY) return super.schedule(team, competition)
        // Football lists a club's matches in every cup under "all".
        val isFootball = competition.sport == Sport.FOOTBALL
        val base = "$SITE/site/v2/sports/${if (isFootball) "soccer/all" else path(competition)}/teams/${team.id.substringAfterLast('/')}/schedule"
        return (if (isFootball) listOf(base, "$base?fixture=true") else listOf(base))
            .flatMap { address -> http.json(address, Espn.Board.serializer(), 600_000).events.flatMap { events(it, competition) } }.associateBy { it.id }.values.sortedBy { it.start }
    }

    override suspend fun standings(competition: Competition): List<StandingsTable> {
        // Tennis ranks players elsewhere.
        if (competition.sport == Sport.TENNIS) return emptyList()
        return tables(http.json("$SITE/v2/sports/${path(competition)}/standings", Espn.Standings.serializer(), 1_800_000), competition)
    }

    override suspend fun recap(event: SportEvent, competition: Competition): EventRecap {
        if (event.isRace || competition.sport == Sport.TENNIS) return EventRecap()
        return recap(http.json("$SITE/site/v2/sports/${path(competition)}/summary?event=${event.id.substringAfterLast('/')}", Espn.Summary.serializer(), if (event.isLive) 25_000 else 1_800_000), event)
    }

    companion object {
        private val NEW_YORK = ZoneId.of("America/New_York")
        private fun path(competition: Competition) = (competition.source as SportSource.Espn).path
        /** "espn/soccer/": ids are unique within one of ESPN's sports. */
        private fun prefix(competition: Competition) = "espn/${(competition.source as? SportSource.Espn)?.path?.substringBefore('/').orEmpty()}/"

        /** ESPN files an event under its day in New York. The boards of some sports are small enough to ask for a month at a time. */
        fun dates(from: Long, until: Long, wholeMonths: Boolean): List<String> {
            fun day(time: Long): LocalDate = Instant.ofEpochMilli(time).atZone(NEW_YORK).toLocalDate()
            // An end at midnight exactly belongs to the day before.
            val last = day(maxOf(from, until - 1))
            val format = DateTimeFormatter.ofPattern(if (wholeMonths) "yyyyMM" else "yyyyMMdd", Locale.ROOT)
            return generateSequence(day(from).let { if (wholeMonths) it.withDayOfMonth(1) else it }) { if (wholeMonths) it.plusMonths(1) else it.plusDays(1) }
                .takeWhile { it <= last }.map(format::format).toList()
        }

        fun events(event: Espn.Event, asked: Competition): List<SportEvent> {
            // A club's schedule crosses competitions.
            val competition = event.league?.let { league -> Competition.all.firstOrNull { it.source == SportSource.Espn("soccer/${league.slug}") } } ?: asked
            return when (competition.sport) {
                Sport.MOTORSPORT -> event.matches.mapNotNull { map(it, event, competition, session(it), true) }
                Sport.TENNIS -> event.groupings.flatMap { group -> group.matches.mapNotNull { map(it, event, competition, group.grouping?.displayName?.let(::Label), false) } }
                else -> event.matches.take(1).mapNotNull { map(it, event, competition, event.league?.name?.takeIf { competition.sport == Sport.FOOTBALL }?.let(::Label), false) }
            }
        }

        private fun map(match: Espn.Match, event: Espn.Event, competition: Competition, stage: Label?, isRace: Boolean): SportEvent? {
            val start = sportDate(match.date ?: event.date) ?: return null
            val status = match.status ?: event.status
            var sides = match.competitors.mapNotNull { side(it, competition) }
            if (!isRace) {
                if (sides.size != 2) return null
                if (match.competitors.first().homeAway == "away") sides = sides.reversed()
            }
            val state = when {
                status?.type?.name in setOf("STATUS_POSTPONED", "STATUS_CANCELED", "STATUS_ABANDONED") -> EventState.POSTPONED
                status?.type?.state == "in" -> EventState.LIVE
                status?.type?.state == "post" -> EventState.FINISHED
                else -> EventState.SCHEDULED
            }
            // Boards give a coming match "0" on each side, and a coming session its entrants in no order that means anything.
            if (state == EventState.SCHEDULED) sides = if (isRace) emptyList() else sides.map { it.copy(score = null) }
            return SportEvent(
                prefix(competition) + (match.id ?: event.id), competition.id, if (isRace || competition.sport == Sport.TENNIS) event.shortName ?: event.name else null, stage, start,
                match.timeValid ?: true, state, if (state == EventState.LIVE) status?.let { clock(it, competition) } else null, sides, isRace, (match.broadcasts + match.geoBroadcasts).filter { it.isNotEmpty() }.distinct(),
            )
        }

        /** "63'", "Half-time", "Q2 8:01", "End of Q3". The boards write all but the first in English words. */
        fun clock(status: Espn.Status, competition: Competition): Label? {
            val name = status.type?.name
            if (name == "STATUS_HALFTIME") return Label(id = R.string.clock_half_time)
            val clock = status.displayClock
            val period = status.period ?: 0
            if (clock == null || period <= 0 || competition.sport != Sport.BASKETBALL && competition.sport != Sport.AMERICAN_FOOTBALL || name != "STATUS_IN_PROGRESS" && name != "STATUS_END_PERIOD")
                return (status.type?.shortDetail ?: clock)?.let(::Label)
            val halves = competition.id == "ncaa-basketball"
            val isOvertime = period > if (halves) 2 else 4
            if (name == "STATUS_END_PERIOD") return if (isOvertime) Label(id = R.string.clock_end_overtime) else Label(id = if (halves) R.string.clock_end_half else R.string.clock_end_quarter, number = period)
            return if (isOvertime) Label(id = R.string.clock_overtime, more = clock) else Label(id = if (halves) R.string.clock_half else R.string.clock_quarter, number = period, more = clock)
        }

        private fun side(competitor: Espn.Competitor, competition: Competition): SportEvent.Side? {
            val team = competitor.team?.let { team(it, competition) } ?: competitor.athlete?.let { athlete(it, competitor.id, competition) } ?: return null
            return SportEvent.Side(team, competitor.score, competitor.winner == true, competitor.linescores)
        }

        fun team(team: Espn.Team, competition: Competition): SportTeam {
            val name = team.displayName ?: team.name ?: team.abbreviation ?: "?"
            return SportTeam(prefix(competition) + (team.id ?: name), competition.id, name, team.shortDisplayName ?: name, team.logo ?: team.logos.firstOrNull()?.href, team.color)
        }

        private fun athlete(athlete: Espn.Athlete, id: String?, competition: Competition): SportTeam {
            val name = athlete.displayName ?: "?"
            return SportTeam(prefix(competition) + (id ?: athlete.id ?: name), competition.id, name, athlete.shortName ?: name, athlete.flag?.href)
        }

        private fun session(session: Espn.Match): Label? = when (val name = session.type?.abbreviation) {
            "FP1" -> Label(id = R.string.session_practice, number = 1)
            "FP2" -> Label(id = R.string.session_practice, number = 2)
            "FP3" -> Label(id = R.string.session_practice, number = 3)
            "Qual" -> Label(id = R.string.session_qualifying)
            "SS" -> Label(id = R.string.session_sprint_qualifying)
            "SR" -> Label(id = R.string.session_sprint)
            "Race" -> Label(id = R.string.session_race)
            else -> name?.let(::Label)
        }

        fun tables(answer: Espn.Standings, competition: Competition): List<StandingsTable> = answer.children.mapNotNull { group ->
            // The Champions Cup and the like leave the rank out: the order then is the ranking.
            val rows = group.standings?.entries.orEmpty().mapIndexedNotNull { i, entry ->
                val team = entry.team?.let { team(it, competition) } ?: entry.athlete?.let { athlete(it, it.id, competition) } ?: return@mapIndexedNotNull null
                fun stat(vararg types: String) = types.firstNotNullOfOrNull { type -> entry.stats.firstOrNull { it.type == type }?.displayValue?.ifEmpty { null } }
                StandingsTable.Row(
                    team, stat("rank", "playoffseed")?.toIntOrNull() ?: (i + 1), stat("gamesplayed"),
                    // Rugby files its recent form ("LWWLW") under the same name.
                    stat("total")?.takeIf { it.any(Char::isDigit) }, stat("pointdifferential", "pointsdifference"),
                    if (competition.sport == Sport.BASKETBALL || competition.sport == Sport.AMERICAN_FOOTBALL) stat("winpercent") else stat("championshippts", "points"),
                )
            }
            if (rows.isEmpty()) null else StandingsTable(if (answer.children.size == 1) "" else group.name.orEmpty(), rows.sortedBy { it.rank })
        }

        fun recap(summary: Espn.Summary, event: SportEvent): EventRecap {
            val home = event.home?.team?.id?.substringAfterLast('/')
            val moments = summary.keyEvents.mapNotNull { play ->
                val isRed = play.type?.type?.contains("red-card") == true
                if (play.scoringPlay != true && !isRed || play.shootout == true || play.id == null) null
                else EventRecap.Moment(play.id, isRed, play.clock?.displayValue.orEmpty(), play.participants.firstOrNull()?.athlete?.displayName, play.team?.id == home)
            }
            val teams = summary.boxscore?.teams.orEmpty()
            val first = teams.firstOrNull { it.team?.id == home }
            val second = teams.firstOrNull { it.team?.id != home }
            fun value(kind: EventRecap.Kind, team: Espn.BoxTeam?) = team?.statistics?.firstOrNull { FIGURES[it.name] == kind }?.displayValue
            val figures = EventRecap.Kind.entries.mapNotNull { kind ->
                val unit = if (kind == EventRecap.Kind.POSSESSION) " %" else ""
                EventRecap.Figure(kind, (value(kind, first) ?: return@mapNotNull null) + unit, (value(kind, second) ?: return@mapNotNull null) + unit)
            }
            return EventRecap(moments, figures)
        }

        private val FIGURES = mapOf(
            "possessionPct" to EventRecap.Kind.POSSESSION, "totalShots" to EventRecap.Kind.SHOTS, "shotsOnTarget" to EventRecap.Kind.SHOTS_ON_TARGET, "wonCorners" to EventRecap.Kind.CORNERS,
            "foulsCommitted" to EventRecap.Kind.FOULS, "fouls" to EventRecap.Kind.FOULS, "yellowCards" to EventRecap.Kind.YELLOW_CARDS, "redCards" to EventRecap.Kind.RED_CARDS,
            "fieldGoalsMade-fieldGoalsAttempted" to EventRecap.Kind.FIELD_GOALS, "threePointFieldGoalsMade-threePointFieldGoalsAttempted" to EventRecap.Kind.THREE_POINTS,
            "freeThrowsMade-freeThrowsAttempted" to EventRecap.Kind.FREE_THROWS, "totalRebounds" to EventRecap.Kind.REBOUNDS, "assists" to EventRecap.Kind.ASSISTS,
            "steals" to EventRecap.Kind.STEALS, "blocks" to EventRecap.Kind.BLOCKS, "turnovers" to EventRecap.Kind.TURNOVERS, "totalYards" to EventRecap.Kind.TOTAL_YARDS,
            "netPassingYards" to EventRecap.Kind.PASSING_YARDS, "rushingYards" to EventRecap.Kind.RUSHING_YARDS, "firstDowns" to EventRecap.Kind.FIRST_DOWNS,
        )
    }
}
