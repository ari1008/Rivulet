// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.R
import java.util.Locale

/** What someone feels like watching, guessed from a title's genres. Servers say what a title is about, not how it feels. */
enum class Mood(val title: Int) {
    LAUGH(R.string.mood_laugh), FAMILY(R.string.mood_family), THRILL(R.string.mood_thrill), ACTION(R.string.mood_action),
    ROMANCE(R.string.mood_romance), CRY(R.string.mood_cry), ESCAPE(R.string.mood_escape), LEARN(R.string.mood_learn);

    enum class Genre { ACTION, ADVENTURE, COMEDY, CRIME, DOCUMENTARY, DRAMA, FAMILY, FANTASY, HISTORY, HORROR, ROMANCE, SCIFI, THRILLER }

    fun suits(genres: Set<Genre>): Boolean {
        fun none(vararg others: Genre) = others.none { it in genres }
        fun any(vararg others: Genre) = others.any { it in genres }
        return when (this) {
            // A comedy drama or a horror comedy is not what someone after a laugh expects.
            LAUGH -> Genre.COMEDY in genres && none(Genre.DRAMA, Genre.HORROR)
            FAMILY -> Genre.FAMILY in genres && none(Genre.HORROR, Genre.THRILLER)
            THRILL -> any(Genre.HORROR, Genre.THRILLER)
            ACTION -> Genre.ACTION in genres
            ROMANCE -> Genre.ROMANCE in genres
            // Drama alone, or with romance or war.
            CRY -> Genre.DRAMA in genres && none(Genre.COMEDY, Genre.ACTION, Genre.CRIME, Genre.THRILLER, Genre.HORROR, Genre.SCIFI, Genre.FANTASY)
            ESCAPE -> any(Genre.ADVENTURE, Genre.FANTASY, Genre.SCIFI)
            LEARN -> any(Genre.DOCUMENTARY, Genre.HISTORY)
        }
    }

    companion object {
        /** Servers write genres in the library's language: English, French and German are known. A library in another one makes no moods. */
        private val NAMES: Map<String, Set<Genre>> = buildMap {
            fun put(names: String, vararg genres: Genre) = names.split('|').forEach { put(SearchRank.normalized(it), genres.toSet()) }
            put("action", Genre.ACTION); put("adventure|aventure|abenteuer", Genre.ADVENTURE); put("action & adventure|action/adventure", Genre.ACTION, Genre.ADVENTURE)
            put("comedy|comédie|komödie", Genre.COMEDY); put("crime|policier|krimi", Genre.CRIME); put("documentary|documentaire|dokumentarfilm", Genre.DOCUMENTARY)
            put("drama|drame", Genre.DRAMA); put("family|familial|famille|familie|kids|children|enfants|kinder", Genre.FAMILY); put("fantasy|fantastique", Genre.FANTASY)
            put("history|histoire|historique|historie", Genre.HISTORY); put("horror|horreur|épouvante-horreur", Genre.HORROR); put("romance|liebesfilm", Genre.ROMANCE)
            put("science fiction|sci-fi", Genre.SCIFI); put("sci-fi & fantasy|science-fiction & fantastique", Genre.SCIFI, Genre.FANTASY); put("thriller|suspense", Genre.THRILLER)
        }
        fun genres(names: List<String>): Set<Genre> = names.flatMapTo(HashSet()) { NAMES[SearchRank.normalized(it)].orEmpty() }
    }
}

/** A streaming service whose titles make a collection: those it streams, or, for a title nobody asked about, those it made. */
enum class StreamingPlatform(val title: String, private val studios: List<String>, private val providers: List<String>) {
    NETFLIX("Netflix", listOf("netflix"), listOf("netflix")),
    DISNEY("Disney", listOf("disney", "disney+", "walt disney", "pixar", "marvel studios", "lucasfilm", "disneynature"), listOf("disney plus", "disney+")),
    PRIME_VIDEO("Prime Video", listOf("amazon", "prime video"), listOf("amazon prime video")),
    APPLE_TV("Apple TV", listOf("apple tv", "apple tv+", "apple original films", "apple studios"), listOf("apple tv", "apple tv+")),
    HBO_MAX("HBO Max", listOf("hbo", "max originals"), listOf("hbo max", "max")),
    HULU("Hulu", listOf("hulu"), listOf("hulu")),
    PARAMOUNT("Paramount+", listOf("paramount+"), listOf("paramount plus", "paramount+")),
    PEACOCK("Peacock", listOf("peacock"), listOf("peacock")),
    CANAL("Canal+", listOf("canal+"), listOf("canal+")),
    CRUNCHYROLL("Crunchyroll", listOf("crunchyroll"), listOf("crunchyroll"));

    /** JustWatch adds the plan or the reseller: "Netflix Standard with Ads". */
    fun isProvider(name: String) = startsWithOne(name, providers)
    /** Canal+ funds most French films, so only its series are its own. */
    fun made(entry: CatalogEntry) = (this != CANAL || !entry.isFilm) && entry.studios.any { startsWithOne(it, studios) }

    /** Whole words only. */
    private fun startsWithOne(name: String, starts: List<String>): Boolean { val n = name.lowercase(); return starts.any { n == it || n.startsWith("$it ") } }
}

/** A ceremony whose winning films make a collection. No server lists awards. */
enum class FilmAward(val title: String) { OSCAR("Oscars"), CESAR("César"), CANNES("Cannes") }

/** The films that won, by their outside numbers, from Wikidata. A ceremony shows up in the version of the app that comes after it. */
class FilmAwards(private val winners: Map<FilmAward, Winners> = emptyMap()) {
    @kotlinx.serialization.Serializable
    class Winners(val imdb: Set<String> = emptySet(), val tmdb: Set<String> = emptySet())

    /** A series and a film can share a TMDB number. */
    fun won(award: FilmAward, entry: CatalogEntry): Boolean {
        val list = winners[award]?.takeIf { entry.isFilm } ?: return false
        return entry.ids.imdb in list.imdb || entry.ids.tmdb?.toString() in list.tmdb
    }

    companion object {
        fun read(json: String): FilmAwards {
            val byName = kotlinx.serialization.json.Json { ignoreUnknownKeys = true }.decodeFromString<Map<String, Winners>>(json)
            return FilmAwards(FilmAward.entries.mapNotNull { award -> byName[award.name.lowercase()]?.let { award to it } }.toMap())
        }
    }
}

/** Servers name countries in words, in the library's language. The region code puts "France" and "Frankreich" together. */
object CountryName {
    private val codes: Map<String, String> by lazy {
        buildMap {
            // English last, so that it wins where two languages disagree.
            for (locale in listOf(Locale.GERMAN, Locale.FRENCH, Locale.ENGLISH)) for (code in Locale.getISOCountries()) put(SearchRank.normalized(Locale("", code).getDisplayCountry(locale)), code)
            for ((name, code) in listOf("united states of america" to "US", "usa" to "US", "great britain" to "GB", "uk" to "GB", "czech republic" to "CZ",
                "hong kong" to "HK", "macao" to "MO", "turkey" to "TR", "west germany" to "DE")) put(name, code)
        }
    }
    private val known by lazy { Locale.getISOCountries().toSet() }

    /** Null for a name that is no country today ("Soviet Union"). */
    fun code(name: String): String? {
        val plain = SearchRank.normalized(name)
        return if (plain.length == 2 && plain.uppercase() in known) plain.uppercase() else codes[plain]
    }
    fun title(code: String, locale: Locale): String = Locale("", code).getDisplayCountry(locale).ifEmpty { code }
}
