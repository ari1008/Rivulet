// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.services

import com.ari1008.tribune.data.Ids
import kotlinx.serialization.Serializable
import okhttp3.Request

/** A list of titles somebody keeps on MDBList. */
@Serializable data class IdeaList(val id: Long, val name: String)
/** A title of such a list, by its TMDB number. */
@Serializable data class Idea(val isFilm: Boolean, val tmdb: Int)

/** mdblist.com with the person's own key: scores from every review site, and lists that update themselves. */
class MdbList(private val key: String, private val http: ServiceHttp, private val api: String = "https://api.mdblist.com") : RatingSource {
    /** Throws `WrongAccount` for a key MDBList does not know. */
    suspend fun check() { ask("user") }

    override suspend fun ratings(isFilm: Boolean, ids: Ids): List<Rating> {
        val (provider, id) = ids.tmdb?.let { "tmdb" to "$it" } ?: ids.imdb?.let { "imdb" to it } ?: return emptyList()
        return Rating.ordered(ask("$provider/${if (isFilm) "movie" else "show"}/$id/").read<Scores>(SnakeJson).ratings.map { Rating.of(it.source, it.value) })
    }

    suspend fun lists(): List<IdeaList> = ask("lists/user").read<List<ListRow>>(SnakeJson).mapNotNull { row -> IdeaList(row.id ?: return@mapNotNull null, row.name.ifBlank { return@mapNotNull null }) }

    suspend fun ideas(list: Long): List<Idea> {
        val answer = ask("lists/$list/items", "limit" to "60").read<Items>(SnakeJson)
        return (answer.movies + answer.shows).sortedBy { it.rank ?: Int.MAX_VALUE }.mapNotNull { row -> row.id?.takeIf { it > 0 }?.let { Idea(row.mediatype != "show", it) } }.distinct()
    }

    private suspend fun ask(path: String, vararg query: Pair<String, String?>) = http.ask(Request.Builder().url(ServiceHttp.url("$api/$path", *query, "apikey" to key)).build()).checked()

    @Serializable private class Scores(val ratings: List<Score> = emptyList())
    @Serializable private class Score(val source: String? = null, val value: Double? = null)
    @Serializable private class ListRow(val id: Long? = null, val name: String = "")
    @Serializable private class Items(val movies: List<ItemRow> = emptyList(), val shows: List<ItemRow> = emptyList())
    @Serializable private class ItemRow(val id: Int? = null, val rank: Int? = null, val mediatype: String? = null)
}
