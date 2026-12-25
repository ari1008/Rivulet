// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.subtitles

import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.min

/** A subtitle of the one list shown, with the copies of it other services have. */
data class RankedSubtitle(val subtitle: OnlineSubtitle, val release: String?, val match: Match, val score: Int, val copies: List<OnlineSubtitle>) {
    /** Why it should be in sync, best first. */
    enum class Match { EXACT, SAME_RELEASE, SAME_ORIGIN, UNKNOWN, OTHER_RELEASE }

    val id get() = subtitle.id
    val services get() = copies.map { it.service }.distinct()
}

/** Turns what every service found into one list: the preferred language first, then the likeliest to be in sync. */
object SubtitleRanking {
    fun rank(found: List<OnlineSubtitle>, query: SubtitleQuery): List<RankedSubtitle> {
        val file = query.title.fileName?.let(::ReleaseName)
        fun place(s: OnlineSubtitle) = query.languages.indexOf(s.language).let { if (it < 0) query.languages.size else it }
        val sorted = found.distinctBy { it.id }.mapNotNull { rate(it, file, query) }
            .sortedWith(compareBy<RankedSubtitle> { place(it.subtitle) }.thenBy { it.subtitle.isForced }.thenByDescending { it.score }.thenBy { it.id })
        return withoutDuplicates(sorted)
    }

    /** The one to turn on without asking: in that language, with the whole dialogue. */
    fun best(list: List<RankedSubtitle>, language: String, except: Set<String>): RankedSubtitle? =
        list.firstOrNull { it.subtitle.language == language && !it.subtitle.isForced && it.id !in except }

    private fun rate(s: OnlineSubtitle, file: ReleaseName?, query: SubtitleQuery): RankedSubtitle? {
        val releases = s.releases.map { it to ReleaseName(it) }
        val episode = query.title.episode?.let { ReleaseName.Episode(it.season, it.number) }
        val usable = releases.filter { (_, r) -> episode == null || r.episodes.isEmpty() || episode in r.episodes }
        // Every name it goes by is another episode's.
        if (usable.isEmpty() && releases.isNotEmpty() && !s.matchesHash) return null

        val closest = usable.map { (name, release) -> name to fit(release, file) }.maxByOrNull { it.second.first }
        var score = closest?.second?.first ?: 0
        var match = closest?.second?.second ?: RankedSubtitle.Match.UNKNOWN
        if (s.matchesHash) { score += 1000; match = RankedSubtitle.Match.EXACT }
        val (wanted, made) = query.title.framesPerSecond to s.framesPerSecond
        if (!s.matchesHash && wanted != null && made != null && abs(wanted - made) > 0.1) {
            // Made for another speed, it drifts further away minute after minute.
            score -= 150
            match = RankedSubtitle.Match.OTHER_RELEASE
        }
        if (s.isTrusted) score += 15
        if (s.isMachineMade) score -= 120
        if (s.isHearingImpaired) score -= 20
        // Popularity only settles what the names leave open.
        score += min(40, (log10(1.0 + s.downloads.coerceAtLeast(0)) * 8).toInt())
        return RankedSubtitle(s, closest?.first, match, score, listOf(s))
    }

    /** How close a subtitle's release is to the playing file's. */
    fun fit(release: ReleaseName, file: ReleaseName?): Pair<Int, RankedSubtitle.Match> {
        if (file == null || file.words.isEmpty()) return 0 to RankedSubtitle.Match.UNKNOWN
        if (release.words == file.words) return 500 to RankedSubtitle.Match.SAME_RELEASE
        // A longer or shorter cut runs out of sync at the first added scene, whoever made it.
        if (release.origin != null && release.cuts != file.cuts) return -200 to RankedSubtitle.Match.OTHER_RELEASE
        var score = 0
        var match = RankedSubtitle.Match.UNKNOWN
        if (release.origin != null && file.origin != null) {
            val same = release.origin == file.origin
            score += if (same) 100 else if (ReleaseName.Origin.CINEMA in listOf(release.origin, file.origin)) -200 else -80
            match = if (same) RankedSubtitle.Match.SAME_ORIGIN else RankedSubtitle.Match.OTHER_RELEASE
        }
        if (release.service != null && release.service == file.service) score += 40
        if (release.group != null && release.group == file.group && match != RankedSubtitle.Match.OTHER_RELEASE) { score += 200; match = RankedSubtitle.Match.SAME_RELEASE }
        return score to match
    }

    /** The same release in the same language from several services is one row. */
    private fun withoutDuplicates(list: List<RankedSubtitle>): List<RankedSubtitle> {
        val rows = LinkedHashMap<String, RankedSubtitle>()
        for (item in list) {
            val words = item.release?.let { ReleaseName(it).words }.orEmpty()
            // A short name ("BluRay") says too little for two subtitles to be the same one.
            val key = if (words.size < 4) item.id else listOf(item.subtitle.language, item.subtitle.isHearingImpaired, item.subtitle.isForced, words).toString()
            val row = rows[key]
            when {
                row == null -> rows[key] = item
                // Two of one service are two subtitles, whatever their name.
                row.copies.any { it.service == item.subtitle.service } -> rows[item.id] = item
                else -> rows[key] = row.copy(copies = (row.copies + item.subtitle).sortedBy { it.service })
            }
        }
        return rows.values.toList()
    }
}
