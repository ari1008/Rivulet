// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.alerts

import android.content.res.Resources
import com.ari1008.tribune.R
import com.ari1008.tribune.sport.Broadcast
import com.ari1008.tribune.sport.BroadcastGuide
import com.ari1008.tribune.sport.BroadcastLanguage
import com.ari1008.tribune.sport.DAY
import com.ari1008.tribune.sport.EventState
import com.ari1008.tribune.sport.Follows
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportSource
import com.ari1008.tribune.sport.SportsFeed
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.Serializable

/** A notification to show at a time. Its words are chosen when it is planned. */
@Serializable
data class PlannedAlert(val id: String, val at: Long, val title: String, val text: String, /** The match it opens. */ val event: SportEvent? = null)

/** Which matches deserve an alert: those of followed teams and competitions that a French or English channel shows. */
object SportAlerts {
    /** Before the start, time to sit down. */
    const val LEAD = 10 * 60_000L
    const val HORIZON = 3 * DAY
    private const val LIMIT = 40

    /** [words] writes the second line, from the match and its channels. */
    fun plan(events: List<SportEvent>, broadcasts: Map<String, List<Broadcast>>, follows: Follows, now: Long, name: (SportEvent) -> String, words: (SportEvent, List<String>) -> String): List<PlannedAlert> =
        events.mapNotNull { event ->
            val at = event.start - LEAD
            if (event.state != EventState.SCHEDULED || !event.hasTime || at <= now) return@mapNotNull null
            val channels = channels(broadcasts[event.id].orEmpty()).ifEmpty { return@mapNotNull null }
            follows.hasTeamOf(event) to PlannedAlert(event.id, at, name(event), words(event, channels), event)
            // Teams first when there are too many: one was chosen, the other came with its league.
        }.sortedWith(compareBy({ !it.first }, { it.second.at })).take(LIMIT).map { it.second }

    /** The first French channel, and the first English one. */
    private fun channels(broadcasts: List<Broadcast>): List<String> =
        listOf(BroadcastLanguage.FRENCH, BroadcastLanguage.ENGLISH).mapNotNull { language -> broadcasts.firstOrNull { it.language == language }?.channel?.title }
}

/** Gathers the coming matches of what is followed, with the channels that show them. */
class SportAlertPlanner(private val feed: SportsFeed, private val guide: BroadcastGuide, private val resources: Resources, private val hour: (Long) -> String) {
    /** Null when nothing answered: what was planned then stays. */
    suspend fun alerts(follows: Follows, now: Long = System.currentTimeMillis()): List<PlannedAlert>? {
        if (follows.isEmpty) return emptyList()
        val competitions = follows.competitions.mapNotNull(com.ari1008.tribune.sport.Competition::of)
        val until = now + SportAlerts.HORIZON
        val answers = coroutineScope {
            (follows.teams.mapNotNull { team -> team.competition?.let { c -> async { asked { feed.schedule(team, c) } } } } +
                competitions.filter { it.source != SportSource.GuideOnly }.map { c -> async { asked { feed.events(c, now, until) } } }).awaitAll()
        }
        if (answers.isNotEmpty() && answers.all { it == null }) return null
        val events = answers.filterNotNull().flatten().filter { it.start in now..until }.associateBy { it.id }.values +
            competitions.filter { it.source == SportSource.GuideOnly }.flatMap { guide.airings(it, now, (SportAlerts.HORIZON / DAY).toInt()) }
        return SportAlerts.plan(events, guide.broadcasts(events, now), follows, now, { it.name(resources) }) { event, channels ->
            val names = if (channels.size == 2) resources.getString(R.string.alert_two_channels, channels[0], channels[1]) else channels[0]
            resources.getString(R.string.alert_match, event.competition?.name?.say(resources).orEmpty(), hour(event.start), names)
        }
    }

    private suspend fun asked(work: suspend () -> List<SportEvent>): List<SportEvent>? = try { work() } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
}
