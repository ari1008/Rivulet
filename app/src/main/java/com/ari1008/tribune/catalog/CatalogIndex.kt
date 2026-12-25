// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.ServerTag
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleCopies

/** What a search finds. */
data class SearchHits(
    /** Films, series and episodes, best first. */
    val titles: List<Title> = emptyList(),
    val people: List<CreditedPerson> = emptyList(),
    val genres: List<GenreHit> = emptyList(),
) {
    data class GenreHit(val name: String, val titles: List<Title>)

    val isEmpty get() = titles.isEmpty() && people.isEmpty() && genres.isEmpty()

    /** These, then what only the server knows. A title in both is the server's copy, whose marks are fresher, in the place it already had on screen. */
    fun merging(answer: List<Title>): SearchHits {
        val fresh = answer.associateBy { it.id }
        val here = titles.mapTo(HashSet()) { it.id }
        return copy(titles = titles.map { fresh[it.id] ?: it } + answer.filter { it.id !in here }).once()
    }
    /** With what several servers have shown a single time. */
    fun once() = copy(titles = TitleCopies.once(titles), people = people.filterIndexed { i, one -> people.take(i).none { it.name == one.name && ServerTag.nameOn(it.id) != ServerTag.nameOn(one.id) } }, genres = genres.map { it.copy(titles = TitleCopies.once(it.titles)) })
}

/** One server's titles, ready to search without asking it. */
class CatalogIndex(entries: List<CatalogEntry>) {
    private class Person(val person: CreditedPerson, val titles: Int)

    private val titleIndex = FuzzyIndex(entries.asSequence().map { entry ->
        listOf(FuzzyIndex.Text(entry.title.name, TITLE)) + entry.credits.map { FuzzyIndex.Text(it.person.name, PERSON) }
    })
    private val people = people(entries)
    private val peopleIndex = FuzzyIndex(people.asSequence().map { listOf(FuzzyIndex.Text(it.person.name, TITLE)) })
    /** Each genre with its titles, newest first. */
    private val genres: List<Pair<String, IntArray>> = HashMap<String, MutableList<Int>>().also { all ->
        entries.forEachIndexed { i, entry -> for (name in entry.title.genres.toSet()) all.getOrPut(name) { ArrayList() }.add(i) }
    }.toSortedMap().map { (name, places) -> name to places.sortedWith(compareByDescending<Int> { entries[it].title.year ?: 0 }.thenBy { it }).toIntArray() }
    private val genreIndex = FuzzyIndex(genres.asSequence().map { listOf(FuzzyIndex.Text(it.first, TITLE)) })

    /** [entries] are the ones the index was built from, in the same order; their marks may be newer. */
    fun search(query: String, entries: List<CatalogEntry>): SearchHits {
        val length = SearchRank.normalized(query).length
        if (length == 0) return SearchHits()
        // A shorter search would find half the library through its cast.
        val isLong = length >= SHORTEST_PERSON
        return SearchHits(titles(query, entries, if (isLong) PERSON else TITLE), if (isLong) people(query) else emptyList(), if (isLong) genres(query, entries) else emptyList())
    }

    /** Fewest typos first, then names before cast, then the better match, then the newest. */
    private fun titles(query: String, entries: List<CatalogEntry>, maxField: Int): List<Title> {
        val kept = HashMap<Kind, Int>()
        return titleIndex.matches(query, maxField).map { it to SearchRank.of(entries[it.document].title.name, query) }
            .sortedWith(compareBy({ it.first.typos }, { it.first.field }, { -it.second.ordinal }, { -(entries[it.first.document].title.year ?: 0) }, { it.first.document }))
            .map { entries[it.first.document].title }.filter { kept.merge(it.kind, 1, Int::plus)!! <= TITLES }
    }

    /** Fewest typos first, then whoever has the most titles. */
    private fun people(query: String) = peopleIndex.matches(query)
        .sortedWith(compareBy({ it.typos }, { -people[it.document].titles }, { it.document })).take(PEOPLE).map { people[it.document].person }

    private fun genres(query: String, entries: List<CatalogEntry>) = genreIndex.matches(query).sortedWith(compareBy({ it.typos }, { it.document })).take(GENRES).map { match ->
        val (name, places) = genres[match.document]
        SearchHits.GenreHit(name, places.take(TITLES).map { entries[it].title })
    }

    private companion object {
        const val TITLE = 0
        const val PERSON = 1
        const val SHORTEST_PERSON = 3
        /** Most titles of one kind in an answer. */
        const val TITLES = 40
        const val PEOPLE = 20
        const val GENRES = 2

        /** Everyone credited, once each, with a picture when any of their credits has one. */
        fun people(entries: List<CatalogEntry>): List<Person> {
            class Known(var person: CreditedPerson, var last: Int, var titles: Int)
            val found = LinkedHashMap<String, Known>()
            entries.forEachIndexed { i, entry ->
                for ((person) in entry.credits) {
                    val known = found.getOrPut(person.id) { Known(person, -1, 0) }
                    if (known.last != i) { known.last = i; known.titles++ }
                    if (known.person.picture == null && person.picture != null) known.person = person
                }
            }
            return found.values.map { Person(it.person, it.titles) }
        }
    }
}
