// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import android.content.res.Resources
import androidx.annotation.StringRes
import kotlinx.serialization.Serializable

/** Words to show, from a source as they are, or from the app in the device's language. */
@Serializable
data class Label(val text: String = "", @param:StringRes val id: Int = 0, val number: Int? = null, val more: String = "") {
    fun say(resources: Resources): String = when {
        id == 0 -> text
        number != null && more.isNotEmpty() -> resources.getString(id, number, more)
        number != null -> resources.getString(id, number)
        more.isNotEmpty() -> resources.getString(id, more)
        else -> resources.getString(id)
    }
}

/** A club, a national team, or a player or driver: what plays an event. */
@Serializable
class SportTeam(
    /** Source and sport first ("espn/soccer/160"): a club keeps one id in all its competitions. */
    val id: String,
    /** The competition whose source knows the team. */
    val competitionId: String,
    val name: String, val shortName: String, val logo: String? = null,
    /** The club's color as "RRGGBB". */
    val color: String? = null,
) {
    val competition: Competition? get() = Competition.of(competitionId)

    /** The club's color, dark enough for white text; null when unknown. */
    val tint: Triple<Float, Float, Float>? get() {
        val value = color?.takeIf { it.length == 6 }?.toIntOrNull(16) ?: return null
        val parts = listOf(16, 8, 0).map { ((value shr it) and 0xFF) / 255f }
        val scale = parts.max().let { if (it > 0.65f) 0.65f / it else 1f }
        return Triple(parts[0] * scale, parts[1] * scale, parts[2] * scale)
    }

    override fun equals(other: Any?) = other is SportTeam && other.id == id
    override fun hashCode() = id.hashCode()
    override fun toString() = id
}

enum class EventState { SCHEDULED, LIVE, FINISHED, POSTPONED }

/** One match, race or session. */
@Serializable
data class SportEvent(
    val id: String, val competitionId: String,
    /** The race or tournament ("Bahrain Grand Prix"); null for a plain match. */
    val title: String? = null,
    /** "Qualifying", "Round 14". */
    val stage: Label? = null,
    val start: Long,
    /** False when only the day is known. */
    val hasTime: Boolean = true,
    val state: EventState,
    /** The clock of a live event: "63'", "Q2 8:01". */
    val clock: Label? = null,
    /** Home first. A race lists its classification. */
    val sides: List<Side> = emptyList(),
    val isRace: Boolean = false,
    /** The broadcasters its source announces ("ESPN2"), American ones for most competitions. */
    val networks: List<String> = emptyList(),
) {
    /** A match's home or away side; for a race, a line of the classification. */
    @Serializable
    data class Side(val team: SportTeam, val score: String? = null, val isWinner: Boolean = false, /** Points by quarter, half or set. */ val periods: List<String> = emptyList())

    val competition: Competition? get() = Competition.of(competitionId)
    val home: Side? get() = if (isRace) null else sides.firstOrNull()
    val away: Side? get() = if (isRace) null else sides.getOrNull(1)
    val isLive get() = state == EventState.LIVE
    fun involves(teamId: String) = !isRace && sides.any { it.team.id == teamId }

    fun name(resources: Resources): String {
        val home = home; val away = away
        if (home != null && away != null) return "${home.team.shortName} – ${away.team.shortName}"
        return listOfNotNull(title, stage?.say(resources)).joinToString(" · ")
    }

    /** Who plays, when and where, and nothing of how it went. The clock goes too: extra time tells of a draw. */
    val withoutResult: SportEvent get() = copy(clock = null, sides = if (isRace) emptyList() else sides.map { Side(it.team) })
}

class StandingsTable(val name: String, val rows: List<Row>) {
    class Row(
        val team: SportTeam, val rank: Int, val played: String?,
        /** Wins, draws and losses as the sport writes them: "11-2-1". */
        val record: String?,
        val difference: String?, val points: String?,
    )
}

/** What happened in a match, and its figures. */
class EventRecap(val moments: List<Moment> = emptyList(), val figures: List<Figure> = emptyList()) {
    class Moment(val id: String, val isRedCard: Boolean, val clock: String, val player: String?, val isHome: Boolean)
    class Figure(val kind: Kind, val home: String, val away: String)
    enum class Kind {
        POSSESSION, SHOTS, SHOTS_ON_TARGET, CORNERS, FOULS, YELLOW_CARDS, RED_CARDS,
        FIELD_GOALS, THREE_POINTS, FREE_THROWS, REBOUNDS, ASSISTS, STEALS, BLOCKS, TURNOVERS,
        TOTAL_YARDS, PASSING_YARDS, RUSHING_YARDS, FIRST_DOWNS,
    }
}
