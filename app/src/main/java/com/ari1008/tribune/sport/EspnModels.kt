// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull

/** ESPN's answers, reduced to what is shown. Its fields change from sport to sport: nearly all may be missing. */
object Espn {
    @Serializable class Board(@Serializable(LenientList::class) val events: List<Event>)
    @Serializable class Event(
        val id: String, val date: String? = null, val name: String? = null, val shortName: String? = null, val league: League? = null, val status: Status? = null,
        @SerialName("competitions") @Serializable(LenientList::class) val matches: List<Match> = emptyList(),
        @Serializable(LenientList::class) val groupings: List<Grouping> = emptyList(),
    )
    @Serializable class League(val slug: String, val name: String? = null)
    @Serializable class Grouping(val grouping: Name? = null, @SerialName("competitions") @Serializable(LenientList::class) val matches: List<Match> = emptyList())
    @Serializable class Name(val displayName: String? = null)
    @Serializable class Match(
        val id: String? = null, val date: String? = null, val timeValid: Boolean? = null, val type: Kind? = null, val status: Status? = null,
        @Serializable(LenientList::class) val competitors: List<Competitor>,
        @Serializable(Networks::class) val broadcasts: List<String> = emptyList(), @Serializable(Networks::class) val geoBroadcasts: List<String> = emptyList(),
    )
    @Serializable class Kind(val abbreviation: String? = null, val type: String? = null)
    @Serializable class Status(val displayClock: String? = null, val period: Int? = null, val type: StatusType? = null)
    @Serializable class StatusType(val name: String? = null, val state: String? = null, val shortDetail: String? = null)
    @Serializable class Competitor(
        val id: String? = null, val homeAway: String? = null, val winner: Boolean? = null, @Serializable(Score::class) val score: String? = null,
        @Serializable(Scores::class) val linescores: List<String> = emptyList(), val team: Team? = null, val athlete: Athlete? = null,
    )
    @Serializable class Image(val href: String? = null)
    @Serializable class Team(
        val id: String? = null, val name: String? = null, val displayName: String? = null, val shortDisplayName: String? = null, val abbreviation: String? = null,
        val color: String? = null, val logo: String? = null, @Serializable(LenientList::class) val logos: List<Image> = emptyList(),
    )
    @Serializable class Athlete(val id: String? = null, val displayName: String? = null, val shortName: String? = null, val flag: Image? = null)

    @Serializable class TeamList(@Serializable(LenientList::class) val sports: List<Sport> = emptyList()) {
        @Serializable class Sport(@Serializable(LenientList::class) val leagues: List<League> = emptyList())
        @Serializable class League(@Serializable(LenientList::class) val teams: List<Entry> = emptyList())
        @Serializable class Entry(val team: Team)
    }

    @Serializable class Standings(@Serializable(LenientList::class) val children: List<Group> = emptyList()) {
        @Serializable class Group(val name: String? = null, val standings: Table? = null)
        @Serializable class Table(@Serializable(LenientList::class) val entries: List<Entry> = emptyList())
        @Serializable class Entry(val team: Team? = null, val athlete: Athlete? = null, @Serializable(LenientList::class) val stats: List<Stat> = emptyList())
        @Serializable class Stat(val type: String? = null, val displayValue: String? = null)
    }

    @Serializable class Summary(@Serializable(LenientList::class) val keyEvents: List<Play> = emptyList(), val boxscore: Box? = null)
    @Serializable class Box(@Serializable(LenientList::class) val teams: List<BoxTeam> = emptyList())
    @Serializable class BoxTeam(val team: Team? = null, @Serializable(LenientList::class) val statistics: List<Figure> = emptyList())
    @Serializable class Figure(val name: String? = null, val displayValue: String? = null)
    @Serializable class Play(
        val id: String? = null, val type: Kind? = null, val clock: Clock? = null, val team: Team? = null, val scoringPlay: Boolean? = null, val shootout: Boolean? = null,
        @Serializable(LenientList::class) val participants: List<Participant> = emptyList(),
    )
    @Serializable class Clock(val displayValue: String? = null)
    @Serializable class Participant(val athlete: Athlete? = null)

    private fun score(json: kotlinx.serialization.json.JsonElement?): String? = when (json) {
        is JsonPrimitive -> json.contentOrNull
        is JsonObject -> (json["displayValue"] as? JsonPrimitive)?.contentOrNull ?: (json["value"] as? JsonPrimitive)?.doubleOrNull?.let { "${it.toInt()}" }
        else -> null
    }

    /** "2" on a scoreboard, `{"displayValue": "2"}` in a schedule, `{"value": 6}` for a set. */
    object Score : KSerializer<String?> {
        override val descriptor = PrimitiveSerialDescriptor("EspnScore", PrimitiveKind.STRING)
        override fun serialize(encoder: Encoder, value: String?) = encoder.encodeString(value.orEmpty())
        override fun deserialize(decoder: Decoder) = score((decoder as JsonDecoder).decodeJsonElement())
    }
    object Scores : KSerializer<List<String>> {
        override val descriptor = PrimitiveSerialDescriptor("EspnScores", PrimitiveKind.STRING)
        override fun serialize(encoder: Encoder, value: List<String>) = encoder.encodeString(value.joinToString())
        override fun deserialize(decoder: Decoder) = ((decoder as JsonDecoder).decodeJsonElement() as? JsonArray)?.mapNotNull(::score).orEmpty()
    }
    /** Who shows a match: `{"names": ["ESPN"]}` in one list, `{"media": {"shortName": "ESPN"}}` in the other. An unexpected shape costs the channels and not the match. */
    object Networks : KSerializer<List<String>> {
        override val descriptor = PrimitiveSerialDescriptor("EspnNetworks", PrimitiveKind.STRING)
        override fun serialize(encoder: Encoder, value: List<String>) = encoder.encodeString(value.joinToString())
        override fun deserialize(decoder: Decoder): List<String> = ((decoder as JsonDecoder).decodeJsonElement() as? JsonArray)?.flatMap { entry ->
            val fields = entry as? JsonObject ?: return@flatMap emptyList()
            (fields["names"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNull } +
                listOfNotNull(((fields["media"] as? JsonObject)?.get("shortName") as? JsonPrimitive)?.contentOrNull)
        }.orEmpty()
    }
}
