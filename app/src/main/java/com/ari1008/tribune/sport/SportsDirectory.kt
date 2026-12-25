// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import java.text.Collator

/** Where fixtures, scores and tables come from. */
interface SportsFeed {
    /** Events starting from [from] until [until]. A source may return more around it. */
    suspend fun events(competition: Competition, from: Long, until: Long): List<SportEvent>
    /** The teams of the fixtures known around today. */
    suspend fun teams(competition: Competition): List<SportTeam> { val now = System.currentTimeMillis(); return events(competition, now - 30 * DAY, now + 30 * DAY).teams() }
    /** A team's results and coming matches, in any competition the source knows. */
    suspend fun schedule(team: SportTeam, competition: Competition): List<SportEvent> { val now = System.currentTimeMillis(); return events(competition, now - 45 * DAY, now + 60 * DAY).filter { it.involves(team.id) } }
    suspend fun standings(competition: Competition): List<StandingsTable> = emptyList()
    suspend fun recap(event: SportEvent, competition: Competition): EventRecap = EventRecap()
}

internal fun List<SportEvent>.teams(): List<SportTeam> {
    val order = Collator.getInstance()
    return filter { !it.isRace }.flatMap { it.sides }.map { it.team }.distinct().sortedWith { a, b -> order.compare(a.name, b.name) }
}

/** Sends each competition to its source. One may name the same thing twice, and a list cannot show it twice. */
class SportsDirectory(http: SportsHttp) : SportsFeed {
    private val espn = EspnFeed(http)
    private val euroLeague = EuroLeagueFeed(http)
    private val sportsDb = SportsDbFeed(http)
    private val Competition.feed: SportsFeed? get() = when (source) {
        is SportSource.Espn -> espn
        is SportSource.EuroLeague -> euroLeague
        is SportSource.SportsDb -> sportsDb
        SportSource.GuideOnly -> null
    }

    override suspend fun events(competition: Competition, from: Long, until: Long) = competition.feed?.events(competition, from, until)?.filter { it.start in from until until }.orEmpty().distinctBy { it.id }
    // Players and drivers come from the tables, not from a list of teams.
    override suspend fun teams(competition: Competition) = if (competition.sport == Sport.TENNIS || competition.sport == Sport.MOTORSPORT) emptyList() else competition.feed?.teams(competition).orEmpty().distinctBy { it.id }
    override suspend fun schedule(team: SportTeam, competition: Competition) = competition.feed?.schedule(team, competition).orEmpty().distinctBy { it.id }
    override suspend fun standings(competition: Competition) = competition.feed?.standings(competition).orEmpty()
    override suspend fun recap(event: SportEvent, competition: Competition) = competition.feed?.recap(event, competition)?.let { EventRecap(it.moments.distinctBy { m -> m.id }, it.figures.distinctBy { f -> f.kind }) } ?: EventRecap()
}
