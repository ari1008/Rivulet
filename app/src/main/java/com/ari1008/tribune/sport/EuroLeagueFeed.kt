// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import kotlinx.serialization.Serializable
import java.time.Instant
import java.time.ZoneId

/** EuroLeague and EuroCup, from the leagues' own public API: the whole season at once. */
class EuroLeagueFeed(private val http: SportsHttp) : SportsFeed {
    override suspend fun events(competition: Competition, from: Long, until: Long) = season(competition).filter { it.start in from until until }
    override suspend fun schedule(team: SportTeam, competition: Competition) = season(competition).filter { it.involves(team.id) }
    override suspend fun teams(competition: Competition) = season(competition).teams()

    override suspend fun standings(competition: Competition): List<StandingsTable> {
        val round = games(competition).filter { it.played == true && it.phaseType?.code == "RS" }.mapNotNull { it.round }.maxOrNull() ?: return emptyList()
        val answer = http.json("$SITE/v3/competitions/${base(competition)}/rounds/$round/basicstandings", Table.serializer(), 1_800_000)
        return listOf(StandingsTable("", answer.teams.map { StandingsTable.Row(team(it.club, competition), it.position, it.gamesPlayed?.toString(), "${it.gamesWon ?: 0}-${it.gamesLost ?: 0}", it.pointsDifference, it.winPercentage) }))
    }

    private suspend fun season(competition: Competition): List<SportEvent> {
        val now = System.currentTimeMillis()
        return games(competition).mapNotNull { event(it, competition, now) }.sortedBy { it.start }
    }
    private suspend fun games(competition: Competition) = http.json("$SITE/v2/competitions/${base(competition)}/games", Games.serializer(), 60_000).data

    companion object {
        private const val SITE = "https://api-live.euroleague.net"

        /** "E/seasons/E2026". A season is named by the year it starts, in the summer. */
        private fun base(competition: Competition): String {
            val code = (competition.source as SportSource.EuroLeague).code
            return "$code/seasons/$code${seasonStart(System.currentTimeMillis())}"
        }
        /** The year a winter season began: 2026 for 2026-27. */
        fun seasonStart(now: Long): Int = Instant.ofEpochMilli(now).atZone(ZoneId.systemDefault()).let { if (it.monthValue >= 7) it.year else it.year - 1 }

        fun event(game: Game, competition: Competition, now: Long): SportEvent? {
            val start = sportDate(game.utcDate) ?: return null
            val played = game.played == true
            // The API says played or not; a game lasts about two hours.
            val isLive = !played && now >= start && now < start + 9_000_000
            fun side(side: Side, other: Side): SportEvent.Side {
                val hasScore = played || isLive && (side.score ?: 0) + (other.score ?: 0) > 0
                return SportEvent.Side(team(side.club, competition), if (hasScore) side.score?.toString() else null, played && (side.score ?: 0) > (other.score ?: 0))
            }
            return SportEvent(
                "euroleague/${game.identifier}", competition.id, stage = game.roundName?.let(::Label), start = start, hasTime = game.confirmedHour ?: true,
                state = if (played) EventState.FINISHED else if (isLive) EventState.LIVE else EventState.SCHEDULED, sides = listOf(side(game.local, game.road), side(game.road, game.local)),
            )
        }
        private fun team(club: Club, competition: Competition) = SportTeam("euroleague/${club.code}", competition.id, club.name, club.abbreviatedName ?: club.name, club.images?.crest)
    }

    @Serializable class Games(@Serializable(LenientList::class) val data: List<Game>)
    @Serializable class Game(
        val identifier: String, val round: Int? = null, val roundName: String? = null, val phaseType: Phase? = null, val played: Boolean? = null, val confirmedHour: Boolean? = null,
        val utcDate: String? = null, val local: Side, val road: Side,
    )
    @Serializable class Phase(val code: String? = null)
    @Serializable class Side(val club: Club, val score: Int? = null)
    @Serializable class Club(val code: String, val name: String, val abbreviatedName: String? = null, val images: Images? = null)
    @Serializable class Images(val crest: String? = null)
    @Serializable class Table(@Serializable(LenientList::class) val teams: List<Row>)
    @Serializable class Row(
        val position: Int, val gamesPlayed: Int? = null, val gamesWon: Int? = null, val gamesLost: Int? = null, val pointsDifference: String? = null, val winPercentage: String? = null, val club: Club,
    )
}
