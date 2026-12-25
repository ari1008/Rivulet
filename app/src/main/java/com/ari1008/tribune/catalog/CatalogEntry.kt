// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Title
import kotlinx.serialization.Serializable

enum class CreditJob {
    ACTOR, DIRECTOR, WRITER;

    companion object {
        /** Null for the crew nobody searches for. */
        fun of(type: String?): CreditJob? = when (type) {
            "Actor", "GuestStar" -> ACTOR
            "Director" -> DIRECTOR
            "Writer", "Author", "Creator" -> WRITER
            else -> null
        }
    }
}

/** Someone credited on a title, with their number at the server. */
@Serializable
data class CreditedPerson(val id: String, val name: String, val picture: Picture? = null)

@Serializable
data class Credit(val person: CreditedPerson, val job: CreditJob)

/** A film or series of the libraries as the device keeps it: what a list says of it, who made it and who it is by. */
@Serializable
data class CatalogEntry(
    /** Without its summary nor its wide pictures: a large library has to fit in memory. */
    val title: Title,
    val credits: List<Credit> = emptyList(),
    /** Studios and networks as the server names them ("Netflix", "Walt Disney Pictures"). */
    val studios: List<String> = emptyList(),
    /** Where it was made, as region codes ("FR"). */
    val countries: List<String> = emptyList(),
    val ids: Ids = Ids.NONE,
) {
    /** One title kept twice, in two libraries or on two servers, has the same key. */
    val key: String get() = "${title.kind}|" + (ids.imdb ?: ids.tmdb?.toString() ?: "${SearchRank.normalized(title.name)}|${title.year}")

    companion object {
        /** Billing beyond this is extras: it would grow the index more than it helps a search. */
        const val ACTORS = 15
        fun capped(credits: List<Credit>): List<Credit> { var actors = 0; return credits.filter { it.job != CreditJob.ACTOR || ++actors <= ACTORS } }
    }
}

/** One page of a library, and how many titles it holds in all. */
class CatalogPage(val entries: List<CatalogEntry>, val total: Int, /** How many the server sent, some of which may not be films or series. */ val read: Int)

/** A server whose libraries can be read whole. */
interface CatalogSource {
    /** Names the server and the account on it: two accounts see different titles. */
    val owner: String
    /** Each is read, kept and brought up to date apart. */
    val parts: List<CatalogSource> get() = listOf(this)
    suspend fun libraries(): List<Library>
    suspend fun entries(library: Library, start: Int, limit: Int): CatalogPage
}

/** Gives the credits of one person one copy of their name and picture. A large library has hundreds of thousands. */
class CreditPool {
    private val people = HashMap<CreditedPerson, CreditedPerson>()
    private val names = HashMap<String, String>()
    private fun name(text: String) = names.getOrPut(text) { text }
    fun share(entry: CatalogEntry) = entry.copy(
        title = entry.title.copy(genres = entry.title.genres.map(::name)),
        credits = entry.credits.map { Credit(people.getOrPut(it.person) { it.person }, it.job) },
        studios = entry.studios.map(::name), countries = entry.countries.map(::name),
    )
}

/** What the collections need of a film or a series. */
val CatalogEntry.isFilm get() = title.kind == Kind.MOVIE
