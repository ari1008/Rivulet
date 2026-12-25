// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.ChannelName
import com.ari1008.tribune.live.LiveTv
import com.ari1008.tribune.live.Reading
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** Matches sport with the person's own channels. What it reads of the guide is kept until the guide changes. */
class BroadcastGuide(private val live: LiveTv, private val scope: CoroutineScope) {
    private class Reader(val stations: List<Channel>, val countries: Map<String, String?>, val events: EventChannels)
    private var version: Pair<List<Channel>, Int>? = null
    private var reader: Deferred<Reader>? = null
    private val days = LinkedHashMap<LocalDate, Deferred<BroadcastFinder>>()

    /** Moves when the channels or the guide do, once they are read whole. */
    val hasChannels get() = live.state.value.channels.isNotEmpty()
    val isReading get() = live.state.value.let { !it.opened || it.reading != Reading.NOTHING }

    /** Channels by event id, for the events the guide reaches. */
    suspend fun broadcasts(events: List<SportEvent>, now: Long = System.currentTimeMillis()): Map<String, List<Broadcast>> = redone {
        val near = events.filter { it.start in now - DAY..now + 8 * DAY }
        if (near.isEmpty() || !hasChannels) return@redone emptyMap()
        val found = HashMap<String, List<Broadcast>>()
        for ((day, some) in near.groupBy { day(it.start) }) { val finder = finder(day); withContext(Dispatchers.Default) { found += finder.await().broadcasts(some) } }
        val others = reader().let { reader -> withContext(Dispatchers.Default) { reader.await().events.broadcasts(near, found, now) } }
        for ((id, more) in others) found[id] = (found[id].orEmpty() + more).bestFirst()
        found
    }

    /** What the guide lists of a competition no source covers, from the day of [from] on. */
    suspend fun airings(competition: Competition, from: Long, days: Int = 1): List<SportEvent> = redone {
        if (!hasChannels) return@redone emptyList()
        (0L until days).flatMap { i ->
            val day = day(from).plusDays(i)
            // One that runs past midnight belongs to the day it starts.
            finder(day).await().airings(competition, System.currentTimeMillis()).filter { day(it.start) == day }
        }
    }

    /** A guide that changes while it is read is read again. */
    private suspend fun <T> redone(work: suspend () -> T): T {
        repeat(4) { try { return work() } catch (_: CancellationException) { currentCoroutineContext().ensureActive() } }
        return work()
    }

    private fun day(time: Long): LocalDate = Instant.ofEpochMilli(time).atZone(ZoneId.systemDefault()).toLocalDate()

    /** Forgets what was read from an older guide. */
    private fun renew() {
        val state = live.state.value
        val now = state.channels to state.guide
        if (version?.first === now.first && version?.second == now.second) return
        version = now
        reader?.cancel(); reader = null
        days.values.forEach { it.cancel() }; days.clear()
    }

    private fun reader(): Deferred<Reader> {
        renew()
        return reader ?: scope.async {
            val channels = live.state.value.channels
            val countries = live.countries()
            withContext(Dispatchers.Default) {
                Reader(stations(channels, countries), countries, EventChannels(channels, countries))
            }
        }.also { reader = it }
    }

    private fun finder(day: LocalDate): Deferred<BroadcastFinder> {
        val reader = reader()
        days.remove(day)?.let { days[day] = it; return it }
        // A day is a few thousand titles in memory: the last ones looked at are enough.
        while (days.size > 4) days.remove(days.keys.first())
        return scope.async {
            val zone = ZoneId.systemDefault()
            val from = day.atStartOfDay(zone).toInstant().toEpochMilli()
            val read = reader.await()
            // An hour more: a late match can be listed under the next day.
            val airings = live.airings(read.stations, from, from + 25 * 3_600_000L, BroadcastFinder::isWorthReading)
            withContext(Dispatchers.Default) { BroadcastFinder(airings, read.countries, zone) }
        }.also { days[day] = it }
    }

    companion object {
        fun stations(channels: List<Channel>, countries: Map<String, String?>): List<Channel> {
            // "beIN 1 FHD", "HD" and "4K" show the same thing: the best picture stands for all. The channels known to speak
            // neither French nor English are left out: they are half of a big list.
            val best = LinkedHashMap<String, Pair<Channel, Int>>()
            for (c in channels) {
                val country = countries[c.id]
                if (BroadcastLanguage.of(country) == BroadcastLanguage.OTHER) continue
                val name = ChannelName.of(c)
                val quality = name.quality?.ordinal ?: -1
                val key = "${name.station}|${country.orEmpty()}"
                if (quality > (best[key]?.second ?: -2)) best[key] = c to quality
            }
            return best.values.map { it.first }
        }
    }
}
