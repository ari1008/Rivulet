// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.tonight

import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.sport.Competition
import com.ari1008.tribune.sport.EventState
import com.ari1008.tribune.sport.Follows
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportSource
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** What an evening holds: which matches, episodes and films, in what order. */
object TonightPlan {
    private const val MATCHES = 10
    private const val SHOWS = 8

    /** From late afternoon until early morning. Before five, it is still the evening before. */
    data class Evening(val start: Long, val end: Long)
    fun evening(now: Long, zone: ZoneId = ZoneId.systemDefault()): Evening {
        val time = Instant.ofEpochMilli(now).atZone(zone)
        val day: LocalDate = if (time.hour < 5) time.toLocalDate().minusDays(1) else time.toLocalDate()
        return Evening(day.atTime(17, 0).atZone(zone).toInstant().toEpochMilli(), day.plusDays(1).atTime(5, 0).atZone(zone).toInstant().toEpochMilli())
    }

    /** Where the person's matches can be: what they follow, and every competition of their teams' sports, as a club also plays cups. */
    fun competitions(follows: Follows): List<Competition> {
        val sports = follows.teams.mapNotNullTo(HashSet()) { it.competition?.sport }
        return Competition.all.filter { it.source != SportSource.GuideOnly && (it.sport in sports || follows.has(it)) }
    }

    /** Their own teams first, then what is on now, then by time. */
    fun matches(events: List<SportEvent>, evening: Evening, isMine: (SportEvent) -> Boolean): List<SportEvent> = events
        .filter { it.state != EventState.POSTPONED && (it.isLive || it.hasTime && it.start in evening.start until evening.end) }.distinctBy { it.id }
        .sortedWith(compareBy({ !isMine(it) }, { !it.isLive }, { it.start }, { it.id })).take(MATCHES)

    /** The next episode of each series being watched. */
    fun episodes(resume: List<Title>): List<Title> = resume.filter { it.kind == Kind.EPISODE }.distinctBy { it.seriesId ?: it.id }.take(SHOWS)

    /** Films to suggest one at a time: those the person kept, then the others, each in an order that holds all evening. */
    fun films(kept: List<Title>, others: List<Title>, evening: Evening): List<Title> {
        fun drawn(titles: List<Title>) = titles.filter { it.kind == Kind.MOVIE && !it.played }.map { draw(it, evening) to it }.sortedWith { a, b -> a.first.compareTo(b.first) }.map { it.second }
        return (drawn(kept) + drawn(others)).distinctBy { it.id }
    }
    /** A number that looks drawn at random, and is the same each time the page opens this evening. */
    private fun draw(title: Title, evening: Evening): ULong = "${title.id}|${evening.start}".encodeToByteArray().fold(14_695_981_039_346_656_037UL) { hash, byte -> (hash xor byte.toUByte().toULong()) * 1_099_511_628_211UL }

    /** When a film started now would be over; null when its length is not known. */
    fun end(film: Title, now: Long): Long? = if (film.runtimeMs > 0) now + film.remainingMs else null
    /** The next match to start, when the film would be over before it. */
    fun matchAfter(end: Long, now: Long, matches: List<SportEvent>): SportEvent? =
        matches.filter { it.state == EventState.SCHEDULED && it.start > now }.minByOrNull { it.start }?.takeIf { end <= it.start }
}
