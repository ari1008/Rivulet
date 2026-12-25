// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import kotlinx.serialization.Serializable

/** What the big databases call a title. */
@Serializable
data class Ids(val imdb: String? = null, val tmdb: Int? = null, val tvdb: Int? = null) {
    val isEmpty get() = this == NONE

    companion object {
        val NONE = Ids()

        /** One server writes "Imdb" on a film and "IMDB" on a series. */
        fun of(raw: Map<String, String?>?): Ids {
            val ids = raw.orEmpty().entries.associate { it.key.lowercase() to it.value?.trim() }
            return Ids(ids["imdb"]?.takeIf { it.startsWith("tt") }, ids["tmdb"]?.toIntOrNull()?.takeIf { it > 0 }, ids["tvdb"]?.toIntOrNull()?.takeIf { it > 0 })
        }
    }
}

/** A title as services outside the server know it. [name] and [ids] are the film's, or the series' for an episode. */
data class Identity(
    val name: String, val year: Int?, val ids: Ids = Ids.NONE, val episode: Episode? = null,
    /** The playing file's name, which says what release it is. */
    val fileName: String? = null, val framesPerSecond: Double? = null,
) {
    @Serializable data class Episode(val season: Int, val number: Int, val ids: Ids = Ids.NONE)

    companion object {
        /** From what is on screen alone. Null for what no service knows, such as a home video. */
        fun of(title: Title): Identity? = when (title.kind) {
            Kind.MOVIE, Kind.SERIES -> Identity(title.name, title.year)
            // An episode's year is not its series'.
            Kind.EPISODE -> title.number?.let { Identity(title.seriesName ?: return null, null, episode = Episode(title.seasonNumber ?: 1, it)) }
            else -> null
        }
    }
}
