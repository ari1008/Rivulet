// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** The sport of one day. */
data class SportDay(
    val day: LocalDate,
    val events: Map<String, List<SportEvent>> = emptyMap(),
    val broadcasts: Map<String, List<Broadcast>> = emptyMap(),
    val isLoading: Boolean = false,
    /** Competitions whose source did not answer. */
    val failed: Set<String> = emptySet(),
) {
    class Section(val competition: Competition, val events: List<SportEvent>)

    /** The followed teams' events, then the live ones in followed competitions. */
    fun highlights(follows: Follows, sport: Sport? = null): List<SportEvent> {
        val all = Competition.all.filter { sport == null || it.sport == sport }.flatMap { events[it.id].orEmpty() }
        return ordered(all.filter(follows::hasTeamOf)) + ordered(all.filter { it.isLive && !follows.hasTeamOf(it) && follows.caresAbout(it) })
    }

    /** Followed competitions first, then the catalog's order. A null [sport] shows all. */
    fun sections(sport: Sport?, follows: Follows): List<Section> = Competition.all.filter { sport == null || it.sport == sport }.sortedByDescending(follows::has)
        .mapNotNull { competition -> events[competition.id]?.takeIf { it.isNotEmpty() }?.let { Section(competition, ordered(it)) } }

    private companion object {
        /** Live first, then by time. */
        fun ordered(events: List<SportEvent>) = events.sortedWith(compareBy({ !it.isLive }, { it.start }, { it.id }))
    }
}

/** Loads a day of sport, and finds its channels. */
class SportsHub(private val feed: SportsFeed, private val guide: BroadcastGuide, private val store: SportStore) {
    private val _state = MutableStateFlow(SportDay(LocalDate.now()))
    val state = _state.asStateFlow()

    private fun span(day: LocalDate): Pair<Long, Long> { val zone = ZoneId.systemDefault(); return day.atStartOfDay(zone).toInstant().toEpochMilli() to day.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli() }

    /** Shows [day]. Competitions appear as their sources answer; some take several seconds. */
    suspend fun show(day: LocalDate) {
        if (day != _state.value.day) _state.value = SportDay(day)
        load(Competition.all)
    }

    /** Asks again for the competitions with something on now or about to start. */
    suspend fun refreshLive(now: Long = System.currentTimeMillis()) {
        val events = _state.value.events
        load(Competition.all.filter { c -> events[c.id]?.any { it.isLive || it.state == EventState.SCHEDULED && it.start < now + 600_000 } == true })
    }

    private suspend fun load(competitions: List<Competition>) {
        if (competitions.isEmpty()) return
        val day = _state.value.day
        val (from, until) = span(day)
        change(day) { it.copy(isLoading = true) }
        try {
            // Scores show as they arrive; their channels follow, however long the guide takes to read.
            coroutineScope {
                val answers = competitions.filter { it.source != SportSource.GuideOnly }.map { competition ->
                    launch {
                        val found = try { feed.events(competition, from, until) } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
                        change(day) { if (found == null) it.copy(failed = it.failed + competition.id) else it.copy(events = it.events + (competition.id to found), failed = it.failed - competition.id) }
                        if (!found.isNullOrEmpty()) this@coroutineScope.launch { find(found, day) }
                    }
                }
                launch { answers.joinAll(); change(day) { it.copy(isLoading = false) } }
            }
        } finally { change(day) { it.copy(isLoading = false) } }
        findGuideOnly(day)
    }

    /** Matches the day with the TV guide. Called again when the guide changes. */
    suspend fun findBroadcasts() {
        val state = _state.value
        find(state.events.values.flatten(), state.day)
        findGuideOnly(state.day)
    }

    private suspend fun find(events: List<SportEvent>, day: LocalDate) {
        val found = guide.broadcasts(events)
        change(day) { it.copy(broadcasts = it.broadcasts - events.map { e -> e.id }.toSet() + found) }
        store.remember(found, events)
    }

    private suspend fun findGuideOnly(day: LocalDate) {
        for (competition in Competition.all) if (competition.source == SportSource.GuideOnly) {
            val airings = guide.airings(competition, span(day).first)
            change(day) { it.copy(events = it.events + (competition.id to airings)) }
            if (airings.isNotEmpty()) find(airings, day)
        }
    }

    /** Another day picked meanwhile owns the state now. */
    private fun change(day: LocalDate, how: (SportDay) -> SportDay) = _state.update { if (it.day == day) how(it) else it }
}

internal fun dayOf(time: Long): LocalDate = Instant.ofEpochMilli(time).atZone(ZoneId.systemDefault()).toLocalDate()
