// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import com.ari1008.tribune.R

private const val HOUR = 3_600_000L

enum class Sport(
    val title: Int,
    /** Accent-free words a French or English guide names the sport with. They tell two teams of one club apart: PSG plays football and handball. */
    val guideWords: List<String>,
    /** From the start to the end of the broadcast, breaks included. */
    val usualLength: Long,
) {
    FOOTBALL(R.string.sport_football, listOf("football", "foot", "soccer"), HOUR * 9 / 4),
    BASKETBALL(R.string.sport_basketball, listOf("basket", "basketball", "basket ball"), HOUR * 11 / 4),
    AMERICAN_FOOTBALL(R.string.sport_american_football, listOf("football americain", "american football", "nfl", "ncaaf"), HOUR * 15 / 4),
    RUGBY(R.string.sport_rugby, listOf("rugby"), HOUR * 9 / 4),
    HANDBALL(R.string.sport_handball, listOf("handball", "hand"), HOUR * 9 / 4),
    TENNIS(R.string.sport_tennis, listOf("tennis"), HOUR * 3),
    MOTORSPORT(R.string.sport_motorsport, listOf("formule 1", "formula 1", "auto", "moto", "endurance"), HOUR * 3);

    /** Whether a source answers one day at a time for it, one request each. */
    val isDaily get() = this == BASKETBALL || this == AMERICAN_FOOTBALL || this == TENNIS
}

/** Where the fixtures of a competition come from. */
sealed interface SportSource {
    /** ESPN's public scoreboards, by sport and league path. */
    data class Espn(val path: String) : SportSource
    /** EuroLeague Basketball's own API, by competition code. */
    data class EuroLeague(val code: String) : SportSource
    /** TheSportsDB, by league id. */
    data class SportsDb(val league: Int) : SportSource
    /** No fixture source exists: only the airings the TV guide names. */
    data object GuideOnly : SportSource
}

class Competition private constructor(
    val id: String, val name: Label, val sport: Sport, val source: SportSource,
    /** Accent-free words a guide names the competition with. A race is found by these alone. */
    val guideWords: List<String>,
) {
    /** Whether the source tells the score while a match is on. */
    val hasLiveScores get() = source is SportSource.Espn || source is SportSource.EuroLeague

    companion object {
        private fun espn(id: String, name: Label, sport: Sport, path: String, vararg words: String) = Competition(id, name, sport, SportSource.Espn(path), words.asList())

        val all: List<Competition> = listOf(
            espn("ligue-1", Label("Ligue 1"), Sport.FOOTBALL, "soccer/fra.1", "ligue 1"),
            espn("premier-league", Label("Premier League"), Sport.FOOTBALL, "soccer/eng.1", "premier league"),
            espn("liga", Label("LaLiga"), Sport.FOOTBALL, "soccer/esp.1", "liga", "laliga"),
            espn("serie-a", Label("Serie A"), Sport.FOOTBALL, "soccer/ita.1", "serie a"),
            espn("bundesliga", Label("Bundesliga"), Sport.FOOTBALL, "soccer/ger.1", "bundesliga"),
            espn("champions-league", Label(id = R.string.competition_champions_league), Sport.FOOTBALL, "soccer/uefa.champions", "ligue des champions", "champions league"),
            espn("europa-league", Label("Europa League"), Sport.FOOTBALL, "soccer/uefa.europa", "europa league", "ligue europa"),
            espn("conference-league", Label("Conference League"), Sport.FOOTBALL, "soccer/uefa.europa.conf", "conference league", "ligue conference"),
            espn("club-world-cup", Label(id = R.string.competition_club_world_cup), Sport.FOOTBALL, "soccer/fifa.cwc", "coupe du monde des clubs", "club world cup"),
            espn("nba", Label("NBA"), Sport.BASKETBALL, "basketball/nba", "nba"),
            espn("ncaa-basketball", Label(id = R.string.competition_ncaa_basketball), Sport.BASKETBALL, "basketball/mens-college-basketball", "ncaa", "college basketball"),
            Competition("euroleague", Label("EuroLeague"), Sport.BASKETBALL, SportSource.EuroLeague("E"), listOf("euroleague", "euroligue")),
            Competition("eurocup", Label("EuroCup"), Sport.BASKETBALL, SportSource.EuroLeague("U"), listOf("eurocup", "eurocoupe")),
            Competition("betclic-elite", Label("Betclic Élite"), Sport.BASKETBALL, SportSource.SportsDb(4423), listOf("betclic elite", "pro a")),
            espn("nfl", Label("NFL"), Sport.AMERICAN_FOOTBALL, "football/nfl", "nfl"),
            espn("ncaa-football", Label(id = R.string.competition_ncaa_football), Sport.AMERICAN_FOOTBALL, "football/college-football", "ncaa", "college football"),
            espn("top-14", Label("Top 14"), Sport.RUGBY, "rugby/270559", "top 14"),
            espn("champions-cup", Label("Champions Cup"), Sport.RUGBY, "rugby/271937", "champions cup"),
            espn("six-nations", Label(id = R.string.competition_six_nations), Sport.RUGBY, "rugby/180659", "six nations", "tournoi des 6 nations", "tournoi des six nations"),
            Competition("starligue", Label("Liqui Moly Starligue"), Sport.HANDBALL, SportSource.SportsDb(4536), listOf("starligue", "lidl starligue", "liqui moly starligue")),
            Competition("ehf-champions-league", Label(id = R.string.competition_ehf), Sport.HANDBALL, SportSource.SportsDb(4980), listOf("ligue des champions", "champions league")),
            espn("atp", Label("ATP"), Sport.TENNIS, "tennis/atp", "atp"),
            espn("wta", Label("WTA"), Sport.TENNIS, "tennis/wta", "wta"),
            espn("formula-1", Label(id = R.string.competition_formula_1), Sport.MOTORSPORT, "racing/f1", "formule 1", "formula 1", "f1"),
            Competition("wec", Label("WEC"), Sport.MOTORSPORT, SportSource.SportsDb(4413), listOf("wec", "fia wec", "endurance", "24 heures du mans", "24 hours of le mans")),
            Competition("enduro", Label("Enduro"), Sport.MOTORSPORT, SportSource.GuideOnly, listOf("enduro", "endurogp")),
        )
        private val byId = all.associateBy { it.id }
        fun of(id: String): Competition? = byId[id]
    }
}
