// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.services

import com.ari1008.tribune.catalog.StreamingPlatform
import com.ari1008.tribune.data.Ids
import java.util.Locale
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class ServicesTest {
    private val server = MockWebServer()
    private val http = ServiceHttp(OkHttpClient())
    private val api get() = server.url("/").toString().trimEnd('/')
    @Before fun open() = server.start()
    @After fun close() = server.close()
    private fun answer(text: String, code: Int = 200) = server.enqueue(MockResponse(code, body = text))

    @Test fun `scores in their own scales`() = runBlocking {
        answer("""{"ratings":[{"source":"tmdb","value":74},{"source":"letterboxd","value":3.9},{"source":"imdb","value":7.8},{"source":"tomatoes","value":91},{"source":"metacritic","value":0},{"source":"trakt","value":80},{"source":"popcorn","value":null}]}""")
        val ratings = MdbList("k", http, api).ratings(true, Ids("tt1", 5))
        assertEquals(listOf("91%", "7,8/10", "3,9/5", "7,4/10"), ratings.map { it.text(Locale.FRENCH) })
        assertEquals("/tmdb/movie/5/?apikey=k", server.takeRequest().target)
    }
    @Test fun `by its IMDb number when it has no other`() = runBlocking {
        answer("{}")
        assertTrue(MdbList("k", http, api).ratings(false, Ids("tt1")).isEmpty())
        assertEquals("/imdb/show/tt1/?apikey=k", server.takeRequest().target)
    }
    @Test fun `ideas, films and series in turn`() = runBlocking {
        answer("""{"movies":[{"id":3,"title":"A","release_year":1999},{"id":5,"title":"B"}],"shows":[{"id":9,"title":"C","ids":{"tmdb":4}},{"id":0,"title":"D"}]}""")
        assertEquals(listOf(Idea(true, 3, "A", 1999), Idea(false, 4, "C", null), Idea(true, 5, "B", null)), MdbList("k", http, api).ideas(IdeaList("lists/9/items", "")))
    }
    @Test fun `what a refusal means`() = runBlocking {
        fun <T : ServiceError> refused(code: Int, type: Class<T>) { answer("", code); assertThrows(type) { runBlocking { MdbList("k", http, api).check() } } }
        refused(401, ServiceError.WrongAccount::class.java)
        refused(429, ServiceError.Limit::class.java)
        refused(500, ServiceError.Http::class.java)
        answer("<html>"); assertThrows(ServiceError.Unreadable::class.java) { runBlocking { MdbList("k", http, api).lists() } }
        Unit
    }
    @Test fun `the first account that knows wins, and an empty answer is asked again`() = runBlocking {
        var asked = 0
        val none = object : RatingSource { override suspend fun ratings(isFilm: Boolean, ids: Ids): List<Rating> = throw ServiceError.Unreachable() }
        val some = object : RatingSource { override suspend fun ratings(isFilm: Boolean, ids: Ids) = if (++asked == 1) emptyList() else listOf(Rating(Rating.Source.IMDB, 7.0)) }
        val ratings = Ratings { listOf(none, some) }
        assertTrue(ratings.of(true, Ids(tmdb = 1)).isEmpty())
        repeat(2) { assertEquals(1, ratings.of(true, Ids(tmdb = 1)).size) }
        assertEquals(2, asked)
    }
    @Test fun `where a title streams, in one country`() = runBlocking {
        answer("""{"results":{"FR":{"flatrate":[{"provider_name":"Netflix Standard with Ads"}],"ads":[{"provider_name":"Canal+"}],"buy":[{"provider_name":"Apple TV"}]},"US":{"flatrate":[{"provider_name":"Hulu"}]}}}""")
        assertEquals(setOf(StreamingPlatform.NETFLIX, StreamingPlatform.CANAL), TmdbClient("short", http, api).platforms(true, 7, "FR"))
        assertEquals("/movie/7/watch/providers?api_key=short", server.takeRequest().target)
        answer("", 404)
        assertTrue(TmdbClient("t".repeat(60), http, api).platforms(false, 7, "FR").isEmpty())
        val asked = server.takeRequest()
        assertEquals("/tv/7/watch/providers", asked.target)
        assertEquals("Bearer " + "t".repeat(60), asked.headers["Authorization"])
    }
}
