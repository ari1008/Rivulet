// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.services

import com.ari1008.tribune.R
import com.ari1008.tribune.data.Ids
import kotlinx.serialization.Serializable
import okhttp3.Request

/** A list of titles somebody keeps on MDBList. */
data class IdeaList(/** The path of its items, the same for MDBList's own lists and the person's. */ val path: String, val name: String, val text: Int? = null) {
    companion object {
        /** MDBList's own lists that Seerr has no shelf for. */
        val official = listOf(
            IdeaList("lists/official/most-watched-week/items", "", R.string.ideas_week), IdeaList("lists/official/justwatch-streaming-charts/items", "", R.string.ideas_streaming),
            IdeaList("lists/official/anticipated/items", "", R.string.ideas_anticipated), IdeaList("lists/recommended/rising/items", "", R.string.ideas_rising),
        )
    }
}
/** A title of such a list, by its TMDB number. */
data class Idea(val isFilm: Boolean, val tmdb: Int, val name: String, val year: Int?)

/** mdblist.com with the person's own key: scores from every review site, and lists that update themselves. */
data class MdbList(private val key: String, private val http: ServiceHttp, private val api: String = "https://api.mdblist.com") : RatingSource {
    /** Throws `WrongAccount` for a key MDBList does not know. */
    suspend fun check() { ask("user") }

    override suspend fun ratings(isFilm: Boolean, ids: Ids): List<Rating> {
        val (provider, id) = ids.tmdb?.let { "tmdb" to "$it" } ?: ids.imdb?.let { "imdb" to it } ?: return emptyList()
        return Rating.ordered(ask("$provider/${if (isFilm) "movie" else "show"}/$id/").read<Scores>(SnakeJson).ratings.map { Rating.of(it.source, it.value) })
    }

    /** The person's own lists. */
    suspend fun lists(): List<IdeaList> = ask("lists/user").read<List<ListRow>>(SnakeJson).filter { it.name.isNotBlank() && it.items != 0 }.map { IdeaList("lists/${it.id}/items", it.name) }

    /** Films and series in turn, so that neither hides the other at the start of the row. */
    suspend fun ideas(list: IdeaList): List<Idea> {
        val answer = ask(list.path, "limit" to "20").read<Items>(SnakeJson)
        fun List<ItemRow>?.ideas(isFilm: Boolean) = orEmpty().mapNotNull { row -> (row.ids?.tmdb ?: row.id)?.takeIf { it > 0 && row.title.isNotBlank() }?.let { Idea(isFilm, it, row.title, row.releaseYear) } }
        val films = answer.movies.ideas(true); val series = answer.shows.ideas(false)
        return (0 until maxOf(films.size, series.size)).flatMap { listOfNotNull(films.getOrNull(it), series.getOrNull(it)) }.distinctBy { it.isFilm to it.tmdb }
    }

    private suspend fun ask(path: String, vararg query: Pair<String, String?>) = http.ask(Request.Builder().url(ServiceHttp.url("$api/$path", *query, "apikey" to key)).build()).checked()

    @Serializable private class Scores(val ratings: List<Score> = emptyList())
    @Serializable private class Score(val source: String? = null, val value: Double? = null)
    @Serializable private class ListRow(val id: Long, val name: String = "", val items: Int? = null)
    @Serializable private class Items(val movies: List<ItemRow>? = null, val shows: List<ItemRow>? = null)
    @Serializable private class ItemRow(val id: Int? = null, val title: String = "", val releaseYear: Int? = null, val ids: ItemIds? = null)
    @Serializable private class ItemIds(val tmdb: Int? = null)
}
