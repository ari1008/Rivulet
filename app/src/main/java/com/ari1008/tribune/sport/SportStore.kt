// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import android.content.SharedPreferences
import androidx.core.content.edit
import com.ari1008.tribune.people.Viewer
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer

/** The teams and competitions the person follows. */
@Serializable
data class Follows(val teams: List<SportTeam> = emptyList(), val competitions: List<String> = emptyList()) {
    val isEmpty get() = teams.isEmpty() && competitions.isEmpty()
    fun has(team: SportTeam) = team in teams
    fun has(competition: Competition) = competition.id in competitions
    fun hasTeamOf(event: SportEvent) = !event.isRace && event.sides.any { it.team in teams }
    fun caresAbout(event: SportEvent) = hasTeamOf(event) || event.competitionId in competitions
    fun toggled(team: SportTeam) = copy(teams = if (team in teams) teams - team else teams + team)
    fun toggled(competition: Competition) = copy(competitions = if (competition.id in competitions) competitions - competition.id else competitions + competition.id)
}

/** Scores kept from whoever will watch the match later. */
@Serializable
data class HiddenScores(val isOn: Boolean = false, /** The events whose result may show, with when that was allowed. */ val revealed: Map<String, Long> = emptyMap()) {
    /** Whether [event] has a result the person has not seen. */
    fun hides(event: SportEvent) = isOn && (event.isLive || event.state == EventState.FINISHED) && event.id !in revealed
    /** The event as it may be shown. */
    fun shown(event: SportEvent) = if (hides(event)) event.withoutResult else event
    /** Results older than two months are listed nowhere, so nothing needs to remember them. */
    fun revealing(id: String, now: Long) = copy(revealed = revealed.filterValues { now - it < 60 * DAY } + (id to now))
    fun hiding(id: String) = copy(revealed = revealed - id)
}

/** What sport keeps on the device. */
class SportStore(private val saved: SharedPreferences, /** Whose teams and hidden scores: null for the first person. */ private val viewer: () -> String? = { null }) {
    private fun <T> read(key: String, type: KSerializer<T>): T? = saved.getString(key, null)?.let { runCatching { SportJson.decodeFromString(type, it) }.getOrNull() }
    private fun <T> write(key: String, type: KSerializer<T>, value: T) = saved.edit { putString(key, SportJson.encodeToString(type, value)) }

    private fun own(key: String) = Viewer.key(key, viewer())
    /** Someone else uses the app. */
    fun reload() { _follows.value = read(own("follows"), Follows.serializer()) ?: Follows(); _scores.value = read(own("scores"), HiddenScores.serializer()) ?: HiddenScores() }
    fun forget(viewer: String) = saved.edit { remove(Viewer.key("follows", viewer)); remove(Viewer.key("scores", viewer)) }

    private val _follows = MutableStateFlow(read(own("follows"), Follows.serializer()) ?: Follows())
    val follows = _follows.asStateFlow()
    private val _scores = MutableStateFlow(read(own("scores"), HiddenScores.serializer()) ?: HiddenScores())
    val scores = _scores.asStateFlow()

    fun toggle(team: SportTeam) = keep(_follows.value.toggled(team))
    fun toggle(competition: Competition) = keep(_follows.value.toggled(competition))
    private fun keep(follows: Follows) { _follows.value = follows; write(own("follows"), Follows.serializer(), follows) }

    fun hideScores(isOn: Boolean) = keep(_scores.value.copy(isOn = isOn))
    fun reveal(event: String) = keep(_scores.value.revealing(event, System.currentTimeMillis()))
    fun hideAgain(event: String) = keep(_scores.value.hiding(event))
    private fun keep(scores: HiddenScores) { _scores.value = scores; write(own("scores"), HiddenScores.serializer(), scores) }

    // Where matches were shown

    private val entries = MapSerializer(String.serializer(), BroadcastEntry.serializer())
    private var log: Map<String, BroadcastEntry> = read("log", entries).orEmpty()
    fun shown(event: String): BroadcastEntry? = log[event]

    /** Guides forget what is over before archives do. */
    fun remember(broadcasts: Map<String, List<Broadcast>>, events: List<SportEvent>, now: Long = System.currentTimeMillis()) {
        val updated = log.filterValues { now - it.stop < 8 * DAY }.toMutableMap()
        for (event in events) {
            // A distant schedule can still change.
            val shown = broadcasts[event.id]?.takeIf { it.isNotEmpty() && event.start < now + DAY } ?: continue
            updated[event.id] = BroadcastEntry(shown.map { it.channel.id }, shown.minOf { it.programme.start }, shown.maxOf { it.programme.stop })
        }
        if (updated != log) { log = updated; write("log", entries, updated) }
    }
}
