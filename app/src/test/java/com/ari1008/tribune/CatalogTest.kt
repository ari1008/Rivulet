// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Title
import org.junit.Assert.*
import org.junit.Test

import java.util.Locale

internal fun entry(
    name: String, year: Int? = null, kind: Kind = Kind.MOVIE, id: String = "$name$year", genres: List<String> = emptyList(), studios: List<String> = emptyList(),
    credits: List<Credit> = emptyList(), countries: List<String> = emptyList(), ids: Ids = Ids.NONE, played: Boolean = false, backdrop: Boolean = false,
) = CatalogEntry(Title(id, kind, name, year = year, genres = genres, played = played, backdrop = Picture("http://x/$id").takeIf { backdrop }), credits, studios, countries, ids)
internal fun credit(name: String, job: CreditJob = CreditJob.ACTOR, photo: Boolean = false) = Credit(CreditedPerson(name, name, Picture("http://x/$name").takeIf { photo }), job)

class FuzzyIndexTest {
    private fun found(query: String, vararg titles: String): Set<String> =
        FuzzyIndex(titles.asSequence().map { listOf(FuzzyIndex.Text(it, 0)) }).matches(query).mapTo(HashSet()) { titles[it.document] }
    private fun typos(term: String, word: String, isStart: Boolean = false, limit: Int = 2) = FuzzyIndex.typos(term, word, isStart, limit)

    @Test fun `each kind of mistake counts once`() {
        assertEquals(0, typos("inception", "inception"))
        for (wrong in listOf("incepton", "inceeption", "inceptian", "incpetion")) assertEquals(wrong, 1, typos(wrong, "inception"))
        assertNull(typos("xxxeption", "inception"))
    }
    @Test fun `a wrong first letter counts double`() {
        assertEquals(2, typos("anception", "inception"))
        assertNull(typos("anception", "inception", limit = 1))
    }
    @Test fun `the last word is compared with a start`() {
        assertEquals(0, typos("interst", "interstellar", true))
        assertEquals(1, typos("intrest", "interstellar", true))
        assertNull(typos("interst", "interstellar"))
    }
    @Test fun `longer words may have more typos`() = assertEquals(listOf(0, 1, 1, 2), listOf(4, 5, 8, 9).map(FuzzyIndex::allowedTypos))
    @Test fun `titles are found as they are typed`() {
        assertEquals(setOf("Interstellar", "Inception"), found("in", "Interstellar", "Inception", "Alien"))
        assertEquals(setOf("Interstellar"), found("intersetllar", "Interstellar", "Inception", "Alien"))
        assertEquals(setOf("The Dark Knight"), found("dark kni", "The Dark Knight", "Dark", "Knight Rider"))
        assertEquals(emptySet<String>(), found("dar knight", "The Dark Knight", "Dark", "Knight Rider"))
        assertEquals(emptySet<String>(), found("dume", "Dune"))
        assertEquals(emptySet<String>(), found("  ", "Dune"))
    }
    @Test fun `French spellings and joined words`() {
        assertEquals(1, found("odyssee", "L'Odyssée").size)
        assertEquals(1, found("l'odyssée", "L’Odyssée").size)
        assertEquals(1, found("coeur", "Cœurs perdus").size)
        assertEquals(1, found("spiderman", "Spider-Man: No Way Home").size)
    }
    @Test fun `the most important field is kept`() {
        val index = FuzzyIndex(sequenceOf(listOf(FuzzyIndex.Text("Milk", 0), FuzzyIndex.Text("Harvey Milk", 1)), listOf(FuzzyIndex.Text("Up", 0), FuzzyIndex.Text("Milk", 1))))
        assertEquals(listOf(FuzzyIndex.Match(0, 0, 0), FuzzyIndex.Match(1, 0, 1)), index.matches("milk").sortedBy { it.document })
        assertEquals(listOf(0), index.matches("milk", 0).map { it.document })
    }
}

class CatalogIndexTest {
    private fun search(query: String, vararg entries: CatalogEntry) = CatalogIndex(entries.toList()).search(query, entries.toList())

    @Test fun `exact, then the cast, then typos`() = assertEquals(
        listOf("Wicked", "Elf", "Wicker Park"),
        search("wicked", entry("Wicker Park", 2004), entry("Elf", 2003, credits = listOf(credit("Ann Wicked"))), entry("Wicked", 2024)).titles.map { it.name },
    )
    @Test fun `as good means newest first`() = assertEquals(listOf(2021, 1984), search("dune", entry("Dune", 1984), entry("Dune", 2021)).titles.map { it.year })
    @Test fun `a short search leaves the cast out`() {
        val heat = entry("Heat", credits = listOf(credit("Al Pacino")))
        assertTrue(search("al", heat).isEmpty)
        assertEquals(1, search("pac", heat).titles.size)
    }
    @Test fun `people with the most titles first, with any photo found`() {
        val people = search(
            "nolan", entry("Westworld", credits = listOf(credit("Jonathan Nolan", CreditJob.WRITER))), entry("Tenet", credits = listOf(credit("Christopher Nolan", CreditJob.WRITER))),
            entry("Inception", credits = listOf(credit("Christopher Nolan", CreditJob.WRITER), credit("Christopher Nolan", CreditJob.DIRECTOR, true))),
        ).people
        assertEquals(listOf("Christopher Nolan", "Jonathan Nolan"), people.map { it.name })
        assertNotNull(people[0].picture)
    }
    @Test fun `a genre is a row, newest first`() {
        val genres = search("comedy", entry("Airplane!", 1980, genres = listOf("Comedy")), entry("Barbie", 2023, genres = listOf("Comedy")), entry("Alien", 1979, genres = listOf("Horror"))).genres
        assertEquals(listOf("Comedy"), genres.map { it.name })
        assertEquals(listOf("Barbie", "Airplane!"), genres[0].titles.map { it.name })
    }
    @Test fun `the server's copies take the places on screen, and the rest follows`() {
        val merged = SearchHits(listOf(entry("Heat").title, entry("Heathers").title)).merging(listOf(entry("Heathers", played = true).title, entry("Heatwave").title))
        assertEquals(listOf("Heat", "Heathers", "Heatwave"), merged.titles.map { it.name })
        assertEquals(listOf(false, true, false), merged.titles.map { it.played })
    }
}

class SmartCollectionsTest {
    private fun of(vararg entries: CatalogEntry, awards: FilmAwards = FilmAwards()) = SmartCollections(entries.toList(), awards = awards)

    @Test fun `services hold what they made, newest first`() {
        val platforms = of(entry("Okja", 2017, studios = listOf("Netflix")), entry("Roma", 2018, studios = listOf("Netflix")), entry("Heat", 1995, studios = listOf("Warner Bros."))).platforms
        assertEquals(listOf("NETFLIX"), platforms.map { it.kind.value })
        assertEquals(listOf("Roma", "Okja"), platforms[0].titles.map { it.name })
    }
    @Test fun `where a title streams wins over who made it`() {
        val roma = entry("Roma", 2018, studios = listOf("Netflix"), ids = Ids(tmdb = 7))
        assertTrue(SmartCollections(listOf(roma), mapOf("movie/7" to emptySet())).platforms.isEmpty())
        assertEquals("HULU", SmartCollections(listOf(roma), mapOf("movie/7" to setOf(StreamingPlatform.HULU))).platforms.single().kind.value)
    }
    @Test fun `whole words only, and Canal+ for series alone`() {
        assertFalse(StreamingPlatform.HBO_MAX.made(entry("x", studios = listOf("Hboish"))))
        assertTrue(StreamingPlatform.DISNEY.made(entry("x", studios = listOf("Walt Disney Pictures"))))
        assertFalse(StreamingPlatform.CANAL.made(entry("x", studios = listOf("Canal+"))))
        assertTrue(StreamingPlatform.CANAL.made(entry("x", kind = Kind.SERIES, studios = listOf("Canal+"))))
        assertTrue(StreamingPlatform.NETFLIX.isProvider("Netflix Standard with Ads"))
    }
    @Test fun `genres and decades need two titles`() {
        val c = of(entry("Heat", 1995, genres = listOf("Crime", "Drama")), entry("Casino", 1995, genres = listOf("Crime")), entry("Dune", 2021, genres = listOf("Science Fiction")))
        assertEquals(listOf("Crime"), c.genres.map { it.kind.value })
        assertEquals(listOf("1990"), c.decades.map { it.kind.value })
    }
    @Test fun `people by job, and actors need three titles`() {
        val nolan = credit("Nolan", CreditJob.DIRECTOR); val mann = credit("Mann", CreditJob.DIRECTOR); val lead = credit("Lead"); val extra = credit("Extra")
        val c = of(
            entry("Heat", credits = listOf(mann, lead, extra)), entry("Ali", credits = listOf(mann, lead, extra)), entry("Tenet", credits = listOf(nolan, credit("Nolan", CreditJob.WRITER), lead)),
            entry("Dunkirk", credits = listOf(nolan)), entry("Inception", credits = listOf(credit("Nolan", CreditJob.DIRECTOR, true))), entry("Jaws", credits = listOf(credit("Spielberg", CreditJob.DIRECTOR))),
        )
        assertEquals(listOf("Nolan" to 3, "Mann" to 2), c.directors.map { it.person.name to it.count })
        assertNotNull(c.directors[0].person.picture)
        assertTrue(c.writers.isEmpty())
        assertEquals(listOf("Lead"), c.actors.map { it.person.name })
    }
    @Test fun `a title kept twice is listed once`() {
        val c = of(entry("Roma", 2018, id = "a", studios = listOf("Netflix")), entry("Roma", 2018, id = "b", studios = listOf("Netflix")))
        assertEquals(listOf("a"), c.platforms[0].titles.map { it.id })
    }
    @Test fun `awards are for films, by either number`() {
        val awards = FilmAwards.read("""{"oscar":{"imdb":["tt1"],"tmdb":["5"]}}""")
        val c = of(entry("A", 2000, ids = Ids(imdb = "tt1")), entry("B", 1999, ids = Ids(tmdb = 5)), entry("C", kind = Kind.SERIES, ids = Ids(tmdb = 5)), awards = awards)
        assertEquals(listOf("A", "B"), c[CollectionKind(CollectionKind.Group.AWARD, "OSCAR")]!!.titles.map { it.name })
    }
    @Test fun `covers are spread`() {
        val a = entry("A", 2020, genres = listOf("Crime", "Drama"), backdrop = true); val b = entry("B", 2019, genres = listOf("Crime", "Drama"), backdrop = true)
        val genres = of(a, b).genres
        assertEquals(setOf("A", "B"), genres.mapTo(HashSet()) { it.cover!!.name })
    }
    @Test fun `moods in three languages`() {
        fun moods(vararg names: String) = Mood.entries.filter { it.suits(Mood.genres(names.toList())) }
        assertEquals(listOf(Mood.LAUGH), moods("Comédie"))
        assertEquals(emptyList<Mood>(), moods("Comedy", "Drama"))
        assertEquals(listOf(Mood.CRY), moods("Drame"))
        assertEquals(listOf(Mood.THRILL), moods("Épouvante-Horreur"))
        assertEquals(listOf(Mood.ESCAPE), moods("Science-Fiction & Fantastique"))
    }
    @Test fun `countries in words`() {
        assertEquals(listOf("FR", "DE", "US", "GB", null, "FR"), listOf("France", "Allemagne", "United States of America", "UK", "Soviet Union", "fr").map(CountryName::code))
        assertEquals("États-Unis", CountryName.title("US", Locale.FRENCH))
    }
}
