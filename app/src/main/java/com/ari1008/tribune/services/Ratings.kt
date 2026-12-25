// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.services

import com.ari1008.tribune.R
import com.ari1008.tribune.data.Ids
import java.util.Locale
import kotlin.math.roundToInt

/** A score of a review site, brought to ten. A Rotten Tomatoes 89% is 8.9, a Letterboxd 4.2 is 8.4. */
data class Rating(val source: Source, val value: Double) {
    /** In the order they are shown. [key] is MDBList's name. */
    enum class Source(val key: String, val title: String, val about: Int? = null) {
        TOMATOES("tomatoes", "Rotten Tomatoes"), POPCORN("popcorn", "", R.string.ratings_audience), IMDB("imdb", "IMDb"),
        METACRITIC("metacritic", "Metacritic"), LETTERBOXD("letterboxd", "Letterboxd"), TMDB("tmdb", "TMDB"),
    }

    /** Each source in its own way: "89%", "73/100", "4.2/5", "7.6/10". */
    fun text(locale: Locale): String = when (source) {
        Source.TOMATOES, Source.POPCORN -> "${(value * 10).roundToInt()}%"
        Source.METACRITIC -> "${(value * 10).roundToInt()}/100"
        Source.LETTERBOXD -> String.format(locale, "%.1f/5", value / 2)
        else -> String.format(locale, "%.1f/10", value)
    }

    companion object {
        /** From a source's own scale. Zero is how they all say "no score yet". */
        fun of(key: String?, value: Double?): Rating? {
            val source = Source.entries.firstOrNull { it.key == key } ?: return null
            val ten = when (source) { Source.IMDB -> value; Source.LETTERBOXD -> value?.times(2); else -> value?.div(10) }
            return ten?.takeIf { it > 0 && it <= 10 }?.let { Rating(source, it) }
        }
        fun ordered(ratings: List<Rating?>): List<Rating> = ratings.filterNotNull().distinctBy { it.source }.sortedBy { it.source }
    }
}

/** Whoever can tell the scores of a title. */
interface RatingSource { suspend fun ratings(isFilm: Boolean, ids: Ids): List<Rating> }

/** The scores from the accounts the person connected, the first that has some. What was found is kept while the app runs. */
class Ratings(private val sources: () -> List<RatingSource>) {
    private val known = LinkedHashMap<String, List<Rating>>()
    suspend fun of(isFilm: Boolean, ids: Ids): List<Rating> {
        if (ids.tmdb == null && ids.imdb == null) return emptyList()
        val key = "$isFilm/${ids.tmdb}/${ids.imdb}"
        known[key]?.let { return it }
        for (source in sources()) {
            val found = try { source.ratings(isFilm, ids) } catch (_: ServiceError) { emptyList() }
            // An empty answer is not kept: connecting an account can fill it.
            if (found.isNotEmpty()) { if (known.size > 200) known.remove(known.keys.first()); known[key] = found; return found }
        }
        return emptyList()
    }
}
