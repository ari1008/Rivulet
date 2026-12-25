// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.catalog.SearchRank
import kotlin.math.abs

/** A title that another of the servers has too. */
class TitleCopy(val server: String, val title: Title)

/** The same film or episode on two servers, which agree on neither ids nor exact names. */
object TitleCopies {
    fun isSame(a: Title, b: Title): Boolean = a.kind == b.kind && when (a.kind) {
        // Two databases may date one film a year apart, by its festival or its release.
        Kind.MOVIE, Kind.SERIES -> isSameName(a.name, b.name) && (a.year == null || b.year == null || abs(a.year - b.year) <= 1)
        Kind.EPISODE -> a.number != null && a.number == b.number && a.seasonNumber == b.seasonNumber && a.seriesName != null && b.seriesName != null && isSameName(a.seriesName, b.seriesName)
        else -> false
    }
    /** Names that agree and numbers that do not: a remake of the same year. */
    fun isOther(a: Ids, b: Ids): Boolean {
        val pairs = listOf(a.imdb to b.imdb, a.tmdb to b.tmdb, a.tvdb to b.tvdb).filter { it.first != null && it.second != null }
        return pairs.isNotEmpty() && pairs.none { it.first == it.second }
    }
    private fun isSameName(a: String, b: String) = SearchRank.normalized(a) == SearchRank.normalized(b)

    /** One of each, by its id too: a server may give a title once for each library it is in. Two versions on a single server both stay: it is the one who keeps them apart. The one furthest into the film is shown. */
    fun once(titles: List<Title>): List<Title> {
        val kept = ArrayList<Title>(titles.size)
        val places = HashMap<String, MutableList<Int>>()
        for (title in titles.distinctBy { it.id }) {
            val same = places.getOrPut("${title.kind}|${SearchRank.normalized(title.headline)}") { ArrayList() }
            val at = same.firstOrNull { ServerTag.nameOn(kept[it].id) != ServerTag.nameOn(title.id) && isSame(kept[it], title) }
            if (at == null) { same += kept.size; kept += title } else if (title.positionMs > kept[at].positionMs) kept[at] = title
        }
        return kept
    }
}
