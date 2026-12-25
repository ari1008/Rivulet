// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.catalog.CatalogEntry
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.requests.SeerrError.Reason
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceJson
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class SeerrTest {
    private val server = MockWebServer()
    private val routes = HashMap<String, MockResponse>()
    private val asked = ArrayList<RecordedRequest>()
    @Before fun open() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse { asked += request; return routes["${request.method} ${request.url.encodedPath.removePrefix("/api/v1")}"] ?: MockResponse(404) }
        }
        server.start()
    }
    @After fun close() = server.close()
    private fun respond(route: String, body: String = "{}", code: Int = 200, cookie: String? = null) { routes[route] = MockResponse.Builder().code(code).body(body).apply { if (cookie != null) addHeader("Set-Cookie", cookie) }.build() }
    private fun client(credential: SeerrCredential? = SeerrCredential("abc", false)) = SeerrClient(server.url("/").toString().trimEnd('/'), credential, ServiceHttp(OkHttpClient()), "fr")
    private fun refused(reason: Reason, work: suspend () -> Unit) = assertEquals(reason, assertThrows(SeerrError::class.java) { runBlocking { work() } }.reason)
    private val film = TitleKey(true, 7)

    @Test fun `what is typed becomes an address`() {
        assertEquals("http://192.168.1.20:5055", SeerrClient.address(" 192.168.1.20:5055/ "))
        assertEquals("https://demande.example/sub", SeerrClient.address("https://demande.example/sub/login?x=1"))
        assertNull(SeerrClient.address("http://"))
    }
    @Test fun `every reserved character is escaped`() = runBlocking {
        respond("GET /search", """{"results":[]}""")
        client().search("C++ & l'été/1:2")
        assertTrue(asked[0].target, asked[0].target.startsWith("/api/v1/search?query=C%2B%2B%20%26%20l%27%C3%A9t%C3%A9%2F1%3A2&"))
    }
    @Test fun `the sign-in travels as a cookie or a key`() = runBlocking {
        respond("GET /auth/me", """{"id":3}""")
        client(SeerrCredential("s%3Aone", false)).me(); client(SeerrCredential("k", true)).me()
        assertEquals("connect.sid=s%3Aone", asked[0].headers["Cookie"])
        assertNull(asked[1].headers["Cookie"])
        assertEquals("k", asked[1].headers["X-Api-Key"])
    }
    @Test fun `signing in keeps the session`() = runBlocking {
        respond("POST /auth/jellyfin", """{"id":2,"displayName":"Ana"}""", cookie = "connect.sid=s%3Axyz; Path=/; HttpOnly; SameSite=Lax")
        val (user, credential) = client(null).signIn("ana", "pw")
        assertEquals(2, user.id)
        assertEquals(SeerrCredential("s%3Axyz", false), credential)
        assertEquals("""{"username":"ana","password":"pw"}""", asked[0].body!!.utf8())
    }
    @Test fun `refused sign-ins`() {
        respond("POST /auth/jellyfin", """{"message":"INVALID_CREDENTIALS"}""", 401)
        refused(Reason.WRONG_ACCOUNT) { client(null).signIn("a", "b") }
        respond("POST /auth/local", """{"error":"Password sign-in is disabled."}""", 500)
        refused(Reason.SIGN_IN_DISABLED) { client(null).signInWithEmail("a", "b") }
    }
    @Test fun `only a Seerr that is set up will do`() {
        for (body in listOf("<html></html>", """{"initialized":false}""")) { respond("GET /settings/public", body); refused(Reason.NOT_SEERR) { client(null).info() } }
        respond("GET /settings/public", """{"initialized":true,"applicationTitle":"Demandes"}""")
        assertEquals("Demandes" to server.url("/").toString().trimEnd('/'), runBlocking { client(null).info() })
    }
    @Test fun `a search leaves out people and collections`() = runBlocking {
        respond("GET /search", """{"page":1,"results":[{"id":1,"mediaType":"person","name":"Someone"},
          {"id":2,"mediaType":"movie","title":"Heat","releaseDate":"1995-12-15","posterPath":"/p.jpg"},
          {"id":3,"mediaType":"tv","name":"Dark","firstAirDate":"","mediaInfo":{"tmdbId":3,"status":5}},{"id":4,"mediaType":"collection","title":"A Collection"}]}""")
        val titles = client().search("x")
        assertEquals(listOf("Heat" to "1995", "Dark" to null), titles.map { it.name to it.year })
        assertTrue(titles[0].canRequest)
        assertEquals(Availability.AVAILABLE, titles[1].availability)
    }
    @Test fun `only the seasons nobody asked for`() = runBlocking {
        respond("GET /tv/9", """{"id":9,"name":"Show","seasons":[{"seasonNumber":0},{"seasonNumber":1},{"seasonNumber":2},{"seasonNumber":3},{"seasonNumber":4}],
         "mediaInfo":{"tmdbId":9,"status":4,"seasons":[{"seasonNumber":1,"status":5},{"seasonNumber":2,"status":7}],
           "requests":[{"status":1,"is4k":false,"seasons":[{"seasonNumber":3}]},{"status":3,"is4k":false,"seasons":[{"seasonNumber":4}]},{"status":1,"is4k":true,"seasons":[{"seasonNumber":4}]}]}}""")
        // 1 is in the library, 3 is waiting; 2 was deleted, 4 was declined and only stands in 4K.
        val title = client().title(TitleKey(false, 9))
        assertEquals(listOf(2, 4), title.requestable.map { it.seasonNumber })
        assertTrue(title.canRequest)
    }
    @Test fun `a deleted title can be asked for again, a blocked one cannot`() = runBlocking {
        respond("GET /movie/1", """{"id":1,"title":"A","mediaInfo":{"status":7}}"""); respond("GET /movie/2", """{"id":2,"title":"B","mediaInfo":{"status":6}}""")
        assertTrue(client().title(TitleKey(true, 1)).canRequest)
        assertFalse(client().title(TitleKey(true, 2)).canRequest)
    }
    @Test fun `a request's own answer comes before its title's`() {
        fun state(status: Int, media: Int) = ServiceJson.decodeFromString<SeerrRequest>("""{"id":1,"status":$status,"type":"movie","media":{"tmdbId":5,"status":$media}}""").availability
        assertEquals(
            listOf(Availability.WAITING, Availability.PROCESSING, Availability.PARTIAL, Availability.DECLINED, Availability.FAILED, Availability.AVAILABLE),
            listOf(state(1, 2), state(2, 3), state(2, 4), state(3, 5), state(4, 1), state(5, 5)),
        )
    }
    @Test fun `seasons are sent for a series only`() = runBlocking {
        respond("POST /request", code = 201)
        client().request(film, listOf(1)); client().request(TitleKey(false, 8), listOf(1, 2))
        val (first, second) = asked.map { ServiceJson.parseToJsonElement(it.body!!.utf8()).jsonObject }
        assertEquals(7, first["mediaId"]!!.jsonPrimitive.int)
        assertNull(first["seasons"])
        assertEquals(listOf(1, 2), second["seasons"]!!.jsonArray.map { it.jsonPrimitive.int })
    }
    @Test fun `why a request fails`() {
        for ((code, body, reason) in listOf(Triple(409, "", Reason.ALREADY), Triple(202, "", Reason.NOTHING), Triple(403, """{"message":"Movie Quota exceeded."}""", Reason.QUOTA))) {
            respond("POST /request", body, code); refused(reason) { client().request(film) }
        }
        respond("GET /request", code = 403); respond("GET /auth/me", code = 403)
        refused(Reason.SIGNED_OUT) { client().requests(1) }
        respond("GET /auth/me", """{"id":1}""")
        refused(Reason.NOT_ALLOWED) { client().requests(1) }
    }
    @Test fun `scores from Rotten Tomatoes and IMDb`() = runBlocking {
        respond("GET /movie/7/ratingscombined", """{"rt":{"criticsScore":80,"audienceScore":0},"imdb":{"criticsScore":7.1}}""")
        respond("GET /tv/7/ratings", """{"criticsScore":91}""")
        assertEquals(listOf(8.0, 7.1), client().ratings(true, Ids(tmdb = 7)).map { it.value })
        assertEquals(listOf(9.1), client().ratings(false, Ids(tmdb = 7)).map { it.value })
        assertTrue(client().ratings(true, Ids("tt1")).isEmpty())
    }
    @Test fun `the server's copy, by number or by name and year`() {
        fun entry(id: String, kind: Kind, name: String, year: Int, tmdb: Int?) = CatalogEntry(Title(id, kind, name, year = year), ids = Ids(tmdb = tmdb))
        val entries = listOf(entry("a", Kind.SERIES, "Heat", 1995, 7), entry("b", Kind.MOVIE, "Autre", 1995, 7), entry("c", Kind.MOVIE, "L'Été", 2001, null))
        fun copy(tmdb: Int, name: String, year: String?) = RequestCenter.copy(SeerrTitle(TitleKey(true, tmdb), name, year), entries)?.id
        assertEquals("b", copy(7, "Heat", "1995"))
        assertEquals("c", copy(8, "l'ete", "2001"))
        assertNull(copy(8, "l'ete", null))
        assertNull(copy(9, "Autre", "1995"))
    }
}
