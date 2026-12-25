// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.tracking

import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceJson
import com.ari1008.tribune.tracking.TrackingError.Reason
import com.ari1008.tribune.tracking.TrackingService.SIMKL
import com.ari1008.tribune.tracking.TrackingService.TRAKT
import java.time.ZoneId
import java.util.Collections
import java.util.concurrent.Executors
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonElement
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import mockwebserver3.SocketEffect
import okhttp3.OkHttpClient
import okhttp3.Request
import okio.Buffer
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class TrackingTest {
    @get:Rule val folder = TemporaryFolder()
    private val server = MockWebServer()
    /** The listed answers in turn, then the last one again. A path with none is a network that is down. */
    private val answers = HashMap<String, ArrayDeque<Pair<Int, String>>>()
    private val asked = Collections.synchronizedList(ArrayList<RecordedRequest>())
    private val thread = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val scope = CoroutineScope(thread)
    private val stored = HashMap<TrackingService, String>()
    private var time = 1_700_000_000_000L

    private val heat = Tracked(true, "Heat", 1995, Ids("tt0113277", 949))
    private val pilot = Tracked(false, "Dark", ids = Ids(tmdb = 70523), episode = Identity.Episode(1, 2, Ids(tvdb = 6)))
    private val tokens = """{"access_token":"A2","refresh_token":"R2","expires_in":604800}"""

    @Before fun open() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse = synchronized(answers) {
                val list = answers[request.url.encodedPath] ?: return MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build()
                asked += request
                val (code, body) = if (list.size > 1) list.removeFirst() else list.first()
                MockResponse.Builder().code(code).body(body).build()
            }
        }
        server.start()
    }
    @After fun close() { server.close(); thread.close() }
    private fun answer(path: String, vararg list: Pair<Int, String>) { synchronized(answers) { answers[path] = ArrayDeque(list.toList()) } }
    private val paths get() = asked.map { it.url.encodedPath }
    private val base get() = server.url("/").toString().trimEnd('/')
    private fun client(service: TrackingService, base: String? = null) = TrackingClient(service, "id", ServiceHttp(OkHttpClient()), { time }, base)
    private fun body(request: Request?): JsonElement = Buffer().also { request!!.body!!.writeTo(it) }.readUtf8().let(::json)
    private fun json(text: String) = ServiceJson.decodeFromString<JsonElement>(text)
    private fun refused(reason: Reason, work: suspend () -> Unit) = assertThrows(TrackingError::class.java) { runBlocking { work() } }.also { assertEquals(reason, it.reason) }

    // What is sent

    @Test fun `a scrobble names the series and the episode`() {
        val request = client(TRAKT).request(TrackingEvent.Started(12.3456), pilot, "T")!!
        assertEquals("https://api.trakt.tv/scrobble/start", request.url.toString())
        assertEquals("id", request.header("trakt-api-key"))
        assertEquals("Bearer T", request.header("Authorization"))
        assertEquals(json("""{"progress":12.35,"show":{"title":"Dark","ids":{"tmdb":70523}},"episode":{"season":1,"number":2,"ids":{"tvdb":6}}}"""), body(request))
    }
    @Test fun `simkl is told which app asks`() {
        val url = client(SIMKL).request(TrackingEvent.Rated(8), heat, "T")!!.url
        assertEquals("/sync/ratings", url.encodedPath)
        assertTrue(url.query!!.startsWith("client_id=id&app-name=tribune&app-version="))
    }
    @Test fun `stars are about the series and never the episode`() =
        assertEquals(json("""{"shows":[{"title":"Dark","ids":{"tmdb":70523},"rating":10}]}"""), body(client(SIMKL).request(TrackingEvent.Rated(14), pilot, "T")))
    @Test fun `a like goes to trakt only`() {
        assertEquals("/sync/favorites", client(TRAKT).request(TrackingEvent.Liked(true), heat, "T")!!.url.encodedPath)
        assertEquals("/sync/favorites/remove", client(TRAKT).request(TrackingEvent.Liked(false), heat, "T")!!.url.encodedPath)
        assertNull(client(SIMKL).request(TrackingEvent.Liked(true), heat, "T"))
    }
    @Test fun `the history nests the episode in its series`() {
        assertEquals(
            json("""{"shows":[{"title":"Dark","ids":{"tmdb":70523},"seasons":[{"number":1,"episodes":[{"number":2,"watched_at":"1970-01-01T00:00:00Z"}]}]}]}"""),
            body(client(TRAKT).request(TrackingEvent.Watched(0), pilot, "T")),
        )
        assertEquals(json("""{"episodes":[{"ids":{"tvdb":6},"watched_at":"1970-01-01T00:00:00Z"}]}"""), body(client(TRAKT).request(TrackingEvent.Watched(0), pilot.copy(ids = Ids.NONE), "T")))
    }
    @Test fun `a title the service does not know is seen`() {
        answer("/sync/ratings", 201 to """{"added":{"movies":0},"not_found":{"movies":[{"ids":{}}],"shows":[]}}""")
        refused(Reason.UNKNOWN_TITLE) { client(SIMKL, base).send(TrackingEvent.Rated(8), heat, "T") }
    }

    // Signing in

    private fun code(service: TrackingService, status: Int, body: String) { answer(if (service == TRAKT) "/oauth/device/code" else "/oauth2/device", status to body) }

    @Test fun `signing in waits for the person`() = runBlocking {
        code(SIMKL, 200, """{"device_code":"D","user_code":"AB-CD","verification_uri":"https://simkl.com/pin","verification_uri_complete":"https://simkl.com/pin?user_code=AB-CD","expires_in":900,"interval":5}""")
        answer("/oauth2/token", 400 to """{"error":"authorization_pending"}""", 400 to """{"error":"slow_down"}""", 200 to tokens)
        val client = client(SIMKL, base)
        val code = client.deviceCode()
        assertEquals("https://simkl.com/pin?user_code=AB-CD", code.page)
        val waits = ArrayList<Long>()
        assertEquals("A2", client.tokens(code) { waits += it }.access)
        assertEquals(listOf(5_000L, 5_000L, 10_000L), waits)
    }
    @Test fun `each refusal says what to do`() {
        fun first(service: TrackingService, status: Int, body: String, reason: Reason): TrackingError { code(service, status, body); return refused(reason) { client(service, base).deviceCode() } }
        first(SIMKL, 401, """{"error":"invalid_client","error_description":"Unknown or missing client_id"}""", Reason.WRONG_ID)
        first(SIMKL, 401, """{"error":"invalid_client","error_description":"This client_id is not enabled for OAuth 2.0"}""", Reason.OLD_ID)
        first(TRAKT, 401, """{"error":"invalid_client","error_description":"client not found"}""", Reason.WRONG_ID)
        assertEquals(listOf<Any>("invalid_request", 400), first(SIMKL, 400, """{"error":"invalid_request","error_description":"about id"}""", Reason.REFUSED).details)
        assertEquals(403, first(SIMKL, 403, "<html></html>", Reason.SERVER).status)
        assertEquals(503, first(TRAKT, 503, """{"error":"unavailable"}""", Reason.SERVER).status)
    }
    @Test fun `simkl says when the app needs a secret and trakt when it is refused`() {
        code(SIMKL, 200, """{"device_code":"D","user_code":"X","verification_uri":"https://simkl.com/pin","expires_in":900,"interval":5}""")
        answer("/oauth2/token", 401 to """{"error":"invalid_client"}""")
        refused(Reason.NEEDS_SECRET) { client(SIMKL, base).run { tokens(deviceCode()) {} } }
        code(TRAKT, 200, """{"device_code":"D","user_code":"X","verification_url":"https://auth.trakt.tv/activate","expires_in":600,"interval":1}""")
        answer("/oauth/device/token", 400 to "", 418 to "")
        refused(Reason.DENIED) { client(TRAKT, base).run { tokens(deviceCode()) {} } }
    }
    @Test fun `a client ID loses what a copy brings along`() = assertEquals("ab12CD", TrackingClient.cleaned(" \uFEFFab\n12\u200B\u00A0CD\t"))

    // The accounts

    private val file by lazy { folder.root.resolve("tracking.json") }
    private val secrets = object : TokenStore {
        override fun read(service: TrackingService) = synchronized(stored) { stored[service] }
        override fun write(service: TrackingService, text: String?) { synchronized(stored) { if (text == null) stored.remove(service) else stored[service] = text } }
    }
    /** Everything of a hub happens on its own thread, as in the app. */
    private fun <T> on(work: suspend () -> T): T = runBlocking { withContext(thread) { work() } }
    private fun hub(vararg connected: TrackingService, lasts: Long = 7 * 86_400_000L) = TrackingHub(file, secrets, ServiceHttp(OkHttpClient()), scope, { time }, base).also { hub ->
        on { connected.forEach { hub.connect(it, "id", TrackingTokens("A1", "R1", time + lasts)) } }
    }

    @Test fun `an opinion reaches every service and survives a restart`() {
        answer("/sync/ratings", 201 to "{}"); answer("/sync/favorites", 201 to "{}")
        val hub = hub(TRAKT, SIMKL)
        repeat(2) { on { hub.setOpinion(Opinion(8, true), heat); hub.flush() } }
        // The same opinion again sends nothing.
        assertEquals(listOf("/sync/favorites", "/sync/ratings", "/sync/ratings"), paths.sorted())
        assertEquals(Opinion(8, true), hub().state.value.opinion(heat))
    }
    @Test fun `what was watched without a network is sent later`() {
        val hub = hub(TRAKT)
        on { hub.send(TrackingEvent.Started(0.0), heat); hub.send(TrackingEvent.Stopped(95.0), heat); hub.flush() }
        assertEquals(listOf(TrackingEvent.Watched(time)), hub.state.value.pending.map { it.event })
        answer("/sync/history", 201 to "{}")
        val again = hub()
        on { again.retryPending(); again.flush() }
        assertEquals(emptyList<Any>(), again.state.value.pending)
        assertEquals("/sync/history", paths.last())
    }
    @Test fun `an old token is renewed once for all that waits`() {
        answer("/oauth/token", 200 to tokens); answer("/scrobble/start", 201 to "{}"); answer("/scrobble/pause", 201 to "{}")
        val hub = hub(TRAKT, lasts = 60_000)
        on { hub.send(TrackingEvent.Started(1.0), heat); hub.send(TrackingEvent.Paused(2.0), heat); hub.flush() }
        assertEquals(listOf("/oauth/token", "/scrobble/start", "/scrobble/pause"), paths)
        assertTrue(stored[TRAKT]!!.contains("R2"))
    }
    @Test fun `an access taken back asks to sign in again and keeps the stars`() {
        answer("/sync/ratings", 401 to ""); answer("/oauth/token", 400 to "")
        val hub = hub(TRAKT)
        on { hub.setOpinion(Opinion(10), heat); hub.flush() }
        assertEquals(setOf(TRAKT), hub.state.value.expired)
        assertEquals(1, hub.state.value.pending.size)
        on { hub.disconnect(TRAKT) }
        assertEquals(0, hub.state.value.pending.size)
        assertNull(stored[TRAKT])
    }
    @Test fun `the question comes with somewhere to send stars and no opinion yet`() {
        val hub = hub()
        on { hub.finished(heat) }
        assertNull(hub.toRate.value)
        on { hub.connect(SIMKL, "id", TrackingTokens("A", "R", Long.MAX_VALUE)); hub.finished(pilot) }
        assertEquals(pilot.whole, hub.toRate.value)
        hub.toRate.value = null
        on { hub.setOpinion(Opinion(6), heat); hub.finished(heat) }
        assertNull(hub.toRate.value)
    }

    @Test fun `one event for each thing the person did`() {
        for (path in listOf("start", "pause", "stop")) answer("/scrobble/$path", 201 to "{}")
        val hub = hub(TRAKT)
        val scrobbler = Scrobbler<String>(hub, scope, { heat }, { false })
        on {
            // A stop or a pause before anything played, and the same state again, send nothing.
            scrobbler.stop(0, 100)
            scrobbler.report("1", false, 0, 100)
            scrobbler.report("1", true, 0, 100)
            scrobbler.report("1", true, 10, 100)
            scrobbler.report("1", false, 20, 100)
            scrobbler.report("1", true, 20, 100)
            scrobbler.stop(95, 100)
            scrobbler.stop(95, 100)
            scrobbler.flush(); hub.flush()
        }
        assertEquals(listOf("/scrobble/start", "/scrobble/pause", "/scrobble/start", "/scrobble/stop"), paths)
        assertEquals(listOf(949), hub.state.value.watched.map { it.title.ids.tmdb })
        assertEquals(heat, hub.toRate.value)
    }
    @Test fun `a series is asked about after its last episode only`() {
        answer("/scrobble/start", 201 to "{}"); answer("/scrobble/stop", 201 to "{}")
        val hub = hub(TRAKT)
        fun watch(hasNext: Boolean) = Scrobbler<String>(hub, scope, { pilot }, { hasNext }).let { on { it.report("1", true, 0, 100); it.stop(99, 100); it.flush() } }
        watch(hasNext = true)
        assertNull(hub.toRate.value)
        watch(hasNext = false)
        assertEquals(pilot.whole, hub.toRate.value)
    }

    @Test fun `letterboxd gets one line for each viewing`() {
        val quoted = Tracked(true, "Me, \"You\"", ids = Ids("tt1"))
        val state = TrackingHub.State(opinions = mapOf(heat.key to Opinion(7)), watched = listOf(WatchedFilm(heat, 2 * 86_400_000L), WatchedFilm(heat, 0), WatchedFilm(quoted, 3 * 86_400_000L)))
        assertEquals(
            """
            tmdbID,imdbID,Title,Year,WatchedDate,Rating,Rewatch
            949,tt0113277,Heat,1995,1970-01-01,3.5,false
            949,tt0113277,Heat,1995,1970-01-03,3.5,true
            ,tt1,"Me, ""You${"\"\"\""},,1970-01-04,,false

            """.trimIndent(), TrackingHub.letterboxd(state, ZoneId.of("UTC")),
        )
    }
    @Test fun `every event is kept as it was`() {
        val all = listOf(TrackingEvent.Watched(5), TrackingEvent.Rated(3), TrackingEvent.Unrated, TrackingEvent.Liked(true)).map { TrackingHub.Pending(TRAKT, it, pilot) }
        assertEquals(all, ServiceJson.decodeFromString<List<TrackingHub.Pending>>(ServiceJson.encodeToString(all)))
    }
}
