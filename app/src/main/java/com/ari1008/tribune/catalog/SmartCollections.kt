// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import android.content.res.Resources
import com.ari1008.tribune.R
import com.ari1008.tribune.data.Title
import kotlinx.serialization.Serializable

/** What puts the titles of a collection together. Written in the pages' own state, so that one opens again as it was. */
@Serializable
data class CollectionKind(val group: Group, /** The service, genre, region code, first year… */ val value: String) {
    enum class Group { PLATFORM, MOOD, AWARD, STUDIO, GENRE, COUNTRY, DECADE }

    fun name(resources: Resources): String = when (group) {
        Group.PLATFORM -> StreamingPlatform.valueOf(value).title
        Group.MOOD -> resources.getString(Mood.valueOf(value).title)
        Group.AWARD -> FilmAward.valueOf(value).title
        Group.COUNTRY -> CountryName.title(value, resources.configuration.locales[0])
        Group.DECADE -> resources.getString(R.string.collections_decade, value.toInt())
        else -> value
    }
}

/** Titles that belong together, found on the device from what the servers say of each one. */
class SmartCollection(
    val kind: CollectionKind,
    /** Every title of the libraries, shared by all the collections: a title is in half a dozen. */
    private val all: List<Title>, private val places: List<Int>,
) {
    /** The title whose picture stands for the collection. */
    var cover: Title? = null; internal set
    val count get() = places.size
    /** Newest first. */
    val titles: List<Title> get() = places.map { all[it] }
    internal fun places() = places
}

/** Everyone who made or played in enough of the titles. */
class PersonCollection(val person: CreditedPerson, val count: Int)

/** Every collection the libraries make. [streaming] is where titles stream, by `StreamingGuide.key`. */
class SmartCollections(entries: List<CatalogEntry> = emptyList(), streaming: Map<String, Set<StreamingPlatform>> = emptyMap(), awards: FilmAwards = FilmAwards()) {
    val platforms: List<SmartCollection>
    val moods: List<SmartCollection>
    val awards: List<SmartCollection>
    val studios: List<SmartCollection>
    val genres: List<SmartCollection>
    val countries: List<SmartCollection>
    val decades: List<SmartCollection>
    val directors: List<PersonCollection>
    val writers: List<PersonCollection>
    val actors: List<PersonCollection>

    init {
        // A title in two libraries is listed once, from the first.
        val newest = entries.distinctBy { it.key }.sortedWith(compareByDescending<CatalogEntry> { it.title.year ?: 0 }.thenBy { it.title.name })
        val titles = newest.map { it.title }
        fun group(group: CollectionKind.Group, minimum: Int = MINIMUM, keys: (CatalogEntry) -> Collection<String>): List<SmartCollection> {
            val found = LinkedHashMap<String, MutableList<Int>>()
            newest.forEachIndexed { i, entry -> for (key in keys(entry).toSet()) found.getOrPut(key) { ArrayList() }.add(i) }
            return found.filterValues { it.size >= minimum }.map { (key, places) -> SmartCollection(CollectionKind(group, key), titles, places) }
        }
        fun List<SmartCollection>.largestFirst() = sortedWith(compareByDescending<SmartCollection> { it.count }.thenBy { it.kind.value })
        fun List<SmartCollection>.inOrder(names: List<String>) = sortedBy { names.indexOf(it.kind.value) }

        platforms = group(CollectionKind.Group.PLATFORM, 1) { entry ->
            (streaming[StreamingGuide.key(entry)] ?: StreamingPlatform.entries.filter { it.made(entry) }).map { it.name }
        }.inOrder(StreamingPlatform.entries.map { it.name })
        this.awards = group(CollectionKind.Group.AWARD, 1) { entry -> FilmAward.entries.filter { awards.won(it, entry) }.map { it.name } }.inOrder(FilmAward.entries.map { it.name })
        moods = group(CollectionKind.Group.MOOD) { entry -> val g = Mood.genres(entry.title.genres); Mood.entries.filter { it.suits(g) }.map { it.name } }.inOrder(Mood.entries.map { it.name })
        genres = group(CollectionKind.Group.GENRE) { it.title.genres }.largestFirst()
        // Every co-producer counts as a studio.
        studios = group(CollectionKind.Group.STUDIO) { it.studios }.largestFirst().take(STUDIOS)
        countries = group(CollectionKind.Group.COUNTRY) { it.countries }.largestFirst()
        decades = group(CollectionKind.Group.DECADE) { entry -> listOfNotNull(entry.title.year?.takeIf { it > 0 }?.let { "${it / 10 * 10}" }) }.sortedByDescending { it.kind.value }
        directors = people(newest, CreditJob.DIRECTOR, MINIMUM)
        writers = people(newest, CreditJob.WRITER, MINIMUM)
        // Supporting actors turn up twice in any library.
        actors = people(newest, CreditJob.ACTOR, 3)
        pickCovers(titles)
    }

    private val all get() = platforms + moods + awards + studios + genres + countries + decades
    val isEmpty get() = all.isEmpty() && directors.isEmpty() && writers.isEmpty() && actors.isEmpty()
    operator fun get(kind: CollectionKind): SmartCollection? = all.firstOrNull { it.kind == kind }

    /** A new film tops its service, genre, country and decade at once: each card takes the newest title the fewest others show. */
    private fun pickCovers(titles: List<Title>) {
        val uses = HashMap<Int, Int>()
        for (collection in all) {
            val wide = collection.places().filter { titles[it].backdrop != null }
            val cover = wide.ifEmpty { collection.places().filter { titles[it].poster != null } }.minByOrNull { uses[it] ?: 0 } ?: continue
            uses.merge(cover, 1, Int::plus)
            collection.cover = titles[cover]
        }
    }

    private companion object {
        /** Fewer titles than this is a coincidence, not a collection. */
        const val MINIMUM = 2
        const val STUDIOS = 40
        const val PEOPLE = 60

        fun people(entries: List<CatalogEntry>, job: CreditJob, minimum: Int): List<PersonCollection> {
            class Known(var person: CreditedPerson, var last: Int = -1, var count: Int = 0)
            val found = HashMap<String, Known>()
            entries.forEachIndexed { i, entry ->
                for (credit in entry.credits) if (credit.job == job) {
                    val known = found.getOrPut(credit.person.id) { Known(credit.person) }
                    if (known.last != i) { known.last = i; known.count++ }
                    if (known.person.picture == null) known.person = credit.person
                }
            }
            return found.values.filter { it.count >= minimum }.map { PersonCollection(it.person, it.count) }
                .sortedWith(compareByDescending<PersonCollection> { it.count }.thenBy { it.person.name }.thenBy { it.person.id }).take(PEOPLE)
        }
    }
}
