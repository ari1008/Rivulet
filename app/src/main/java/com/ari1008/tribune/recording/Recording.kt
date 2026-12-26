// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.locks.AdultShield
import kotlinx.serialization.Serializable
import java.time.Instant
import java.time.ZoneId

const val MINUTE_MS = 60_000L

/** What names a channel in a plan or a recording. Its address holds the login, so it is never kept: it is built again to record. */
@Serializable
data class ChannelRef(val id: String, val name: String, val group: String? = null, val isAdult: Boolean = false) {
    constructor(channel: Channel) : this(channel.id, channel.title, channel.group, channel.isAdult)
    /** [locked] are the folders the person shut away. */
    fun isHidden(shield: AdultShield, locked: Set<String> = emptySet()) = group in locked || shield.hides(listOfNotNull(group), isAdult)
}

/** From when to when. */
data class Window(val start: Long, val end: Long) { operator fun contains(time: Long) = time in start until end }

/** Something this device will record. */
@Serializable
data class RecordingPlan(
    val id: String, val channel: ChannelRef, val title: String, val start: Long, val minutes: Int,
    /** ISO days, Monday is 1. Empty records once. */
    val weekdays: Set<Int> = emptySet(),
    val early: Int = 0, val late: Int = 0,
    /** The start of the last window that is over: a plan never records the same one twice. */
    val done: Long? = null,
    /** Who added the subscription it records from for themselves; null for the home's. */
    val who: String? = null,
) {
    /** The window open at [now], or the next one. At the same time of the day whatever the season does to the clocks. */
    fun window(now: Long, zone: ZoneId = ZoneId.systemDefault()): Window? {
        val first = Instant.ofEpochMilli(start).atZone(zone)
        val starts = if (weekdays.isEmpty()) sequenceOf(start) else {
            val today = maxOf(Instant.ofEpochMilli(now).atZone(zone).toLocalDate().minusDays(1), first.toLocalDate())
            (0L..8L).asSequence().map { today.plusDays(it) }.filter { it.dayOfWeek.value in weekdays }.map { it.atTime(first.toLocalTime()).atZone(zone).toInstant().toEpochMilli() }
        }
        return starts.map { Window(it - early * MINUTE_MS, it + (minutes + late) * MINUTE_MS) }.firstOrNull { it.end > now && (done == null || it.start > done) }
    }
    /** The programme itself, without its margins. */
    fun core(window: Window) = Window(window.start + early * MINUTE_MS, window.end - late * MINUTE_MS)
}

enum class RecordingState { RECORDING, COPYING, DONE, STOPPED, /** The app was closed, or the device was off. */ CUT, FAILED }
enum class RecordingTrouble { NO_SPACE, NO_CHANNEL, NO_ANSWER, REFUSED, ENCRYPTED, SERVER_GONE, KEY_REFUSED, /** The device was off all along. */ MISSED }

/** A file on this device: recorded here, or copied from Dispatcharr. */
@Serializable
data class Recording(
    val id: String, val plan: String? = null, val channel: ChannelRef, val title: String,
    /** When its programme began, and until when it records. */
    val start: Long, val until: Long,
    val state: RecordingState, val trouble: RecordingTrouble? = null,
    val bytes: Long = 0, val endedAt: Long? = null,
    /** Dispatcharr's own number for it, when it comes from there. */
    val server: Int? = null, val total: Long? = null,
    /** Taken from the channel's archive, once the programme was over. */
    val isReplay: Boolean = false,
    /** As for its plan. */
    val who: String? = null,
) {
    /** Uses the subscription's stream. */
    val takesLine get() = isRunning || (isReplay && state == RecordingState.COPYING)
    val isRunning get() = state == RecordingState.RECORDING
    val isPlayable get() = bytes > 0 && !isRunning && state != RecordingState.COPYING && (server == null || state == RecordingState.DONE)
    val share: Float? get() = total?.takeIf { it > 0 }?.let { (bytes.toFloat() / it).coerceIn(0f, 1f) }
    val file get() = if (server != null) "$id.mkv" else "$id.ts"
}

@Serializable
internal data class RecordingsFile(val plans: List<RecordingPlan> = emptyList(), val recordings: List<Recording> = emptyList())

object RecordingRules {
    /** Kept free, so that the device still works once a recording has filled it. */
    const val MARGIN = 500L * 1024 * 1024

    /**
     * When each plan really records. With one stream, a margin gives way to the programme before or after it: better a
     * programme whole than two cut. Two programmes at the same time are left as they are, and the page warns of them.
     */
    fun windows(plans: List<RecordingPlan>, now: Long, oneStream: Boolean, zone: ZoneId = ZoneId.systemDefault()): Map<RecordingPlan, Window> {
        val own = plans.mapNotNull { plan -> plan.window(now, zone)?.let { plan to it } }.toMap()
        if (!oneStream) return own
        return own.mapValues { (plan, window) ->
            val core = plan.core(window)
            var (start, end) = window
            for ((other, theirs) in own) if (other.id != plan.id) {
                val before = other.core(theirs)
                if (before.start >= core.end) end = minOf(end, maxOf(core.end, before.start))
                if (before.end <= core.start) start = maxOf(start, before.end)
            }
            Window(start, end)
        }
    }

    fun overlap(window: Window, others: Collection<Window>) = others.any { it.start < window.end && it.end > window.start }

    /** What a plan leaves when its time went by with the device off: a line that says so, rather than nothing at all. */
    fun missed(plans: List<RecordingPlan>, recordings: List<Recording>, now: Long): List<Recording> =
        plans.filter { p -> p.window(now) == null && recordings.none { it.plan == p.id } }
            .map { Recording("missed-${it.id}", it.id, it.channel, it.title, it.start, it.start + it.minutes * MINUTE_MS, RecordingState.FAILED, RecordingTrouble.MISSED, endedAt = now, who = it.who) }

    /** What a closed app leaves: a file cut short, or nothing. A copy starts again by itself. */
    fun reopened(recording: Recording, bytes: Long, now: Long): Recording = when (recording.state) {
        RecordingState.RECORDING -> recording.copy(state = if (bytes > 0) RecordingState.CUT else RecordingState.FAILED, trouble = if (bytes > 0) null else RecordingTrouble.NO_ANSWER, bytes = bytes, endedAt = now)
        RecordingState.COPYING -> recording.copy(bytes = bytes)
        else -> recording
    }
}
