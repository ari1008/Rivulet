// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.alerts

import com.ari1008.tribune.sport.DAY
import com.ari1008.tribune.sport.LenientList
import com.ari1008.tribune.sport.SportsError
import com.ari1008.tribune.sport.SportsHttp
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.coroutines.CancellationException
import okhttp3.HttpUrl.Companion.toHttpUrl
import java.time.DateTimeException
import java.time.LocalDate
import java.time.ZoneId

/** A favourite film or series, as far as looking for its sequel goes. Its IMDb id is the one name every catalog shares. */
data class LikedTitle(val isShow: Boolean, val title: String, val imdb: String)

/** A next season or a sequel, dated or only announced. */
@Serializable
data class Release(
    /** The liked title and what follows it: "tt11280740/season/3". */
    val id: String,
    /** The sequel's name, or the series' with [season]. */
    val title: String, val season: Int? = null, val likedTitle: String,
    /** "2027-01-17". */
    val date: String? = null,
) {
    val day: LocalDate? get() = date?.let(::readDay)
}

internal fun readDay(text: String): LocalDate? = try { LocalDate.parse(text) } catch (_: DateTimeException) { null }

/** Finds what follows a liked title. */
fun interface ReleaseSource { suspend fun after(title: LikedTitle): List<Release> }

/** Seasons from TVmaze, sequels from Wikidata. Both are public and need no key. */
class PublicReleaseSource(private val http: SportsHttp, private val language: () -> String) : ReleaseSource {
    override suspend fun after(title: LikedTitle): List<Release> = if (title.isShow) seasons(title) else sequels(title)

    private suspend fun seasons(title: LikedTitle): List<Release> {
        val show = try { http.json("https://api.tvmaze.com/lookup/shows?imdb=${title.imdb}", Show.serializer(), 7 * DAY, 600) } catch (e: SportsError) {
            // A series it does not know has nothing coming.
            if (e.status == 404) return emptyList()
            throw e
        }
        return releases(http.json("https://api.tvmaze.com/shows/${show.id}/seasons", ListSerializer(Season.serializer()), DAY / 2, 600), title)
    }

    private suspend fun sequels(title: LikedTitle): List<Release> {
        // "mul" holds the names that are the same in every language.
        // Wikidata links films as "followed by", or by their place in a series, from either side.
        val query = "SELECT ?next ?nextLabel (MIN(?day) AS ?date) WHERE { ?film wdt:P345 \"${title.imdb}\". " +
            "{ ?film wdt:P156 ?next } UNION { ?next wdt:P155 ?film } UNION { ?film p:P179/pq:P156 ?next } UNION { ?next p:P179/pq:P155 ?film } " +
            "?next wdt:P31/wdt:P279* wd:Q11424. OPTIONAL { ?next wdt:P577 ?day } " +
            "SERVICE wikibase:label { bd:serviceParam wikibase:language \"${language()},en,mul\". } } GROUP BY ?next ?nextLabel"
        val url = "https://query.wikidata.org/sparql".toHttpUrl().newBuilder().addQueryParameter("format", "json").addQueryParameter("query", query).build()
        return releases(http.json("$url", Answer.serializer(), 3 * DAY, 1_000), title)
    }

    @Serializable class Show(val id: Int)
    @Serializable class Season(val number: Int? = null, val premiereDate: String? = null)
    @Serializable class Answer(val results: Results)
    @Serializable class Results(@Serializable(LenientList::class) val bindings: List<Row>)
    @Serializable class Value(val value: String)
    @Serializable class Row(val next: Value, val nextLabel: Value? = null, val date: Value? = null)

    companion object {
        /** The latest season; the first one is the series itself. */
        fun releases(seasons: List<Season>, title: LikedTitle): List<Release> {
            val last = seasons.maxByOrNull { it.number ?: 0 } ?: return emptyList()
            val number = last.number?.takeIf { it > 1 } ?: return emptyList()
            return listOf(Release("${title.imdb}/season/$number", title.title, number, title.title, last.premiereDate?.takeIf { readDay(it) != null }))
        }

        private val NUMBER = Regex("Q\\d+")
        fun releases(answer: Answer, title: LikedTitle): List<Release> = answer.results.bindings.mapNotNull { row ->
            // Without a name in either language the label is the entry's number.
            val name = row.nextLabel?.value?.takeUnless(NUMBER::matches) ?: return@mapNotNull null
            Release("${title.imdb}/sequel/${row.next.value.substringAfterLast('/')}", name, null, title.title, row.date?.value?.take(10)?.takeIf { readDay(it) != null })
        }
    }
}

/** What was known at the last look. */
@Serializable
data class KnownReleases(val known: Map<String, Release> = emptyMap(), val checked: Set<String> = emptySet(), val at: Long = 0) {
    /** Announced or coming, soonest first; undated ones last. */
    fun coming(today: LocalDate): List<Release> = known.values.filter { it.day?.isAfter(today) ?: true }.sortedWith(compareBy({ it.day ?: LocalDate.MAX }, { it.title }))
}

/** Watches the liked titles, and tells what is new since the last look. */
class ReleaseWatch(private val source: ReleaseSource) {
    /** What is known now, and what to tell at once: a title just liked brings no news. */
    suspend fun check(titles: Collection<LikedTitle>, before: KnownReleases, now: Long): Pair<KnownReleases, List<Release>> {
        val today = java.time.Instant.ofEpochMilli(now).atZone(ZoneId.systemDefault()).toLocalDate()
        val known = HashMap<String, Release>()
        val checked = HashSet<String>()
        val news = ArrayList<Release>()
        for (title in titles.distinctBy { it.imdb }) {
            val found = try { source.after(title) } catch (e: CancellationException) { throw e } catch (_: Exception) {
                // No answer: keep what was known, and stay ready to notice a change.
                known += before.known.filterKeys { it.startsWith(title.imdb + "/") }
                if (title.imdb in before.checked) checked += title.imdb
                continue
            }
            for (release in found) {
                known[release.id] = release
                if (title.imdb in before.checked && isNews(release, before.known[release.id], today)) news += release
            }
            checked += title.imdb
        }
        return KnownReleases(known, checked, now) to news
    }

    private fun isNews(release: Release, before: Release?, today: LocalDate): Boolean =
        (release.day?.isAfter(today) ?: true) && (before == null || release.date != null && release.date != before.date)
}

internal fun noon(day: LocalDate): Long = day.atTime(12, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()

