// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.manage

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.Device
import com.ari1008.tribune.data.EmbyClient
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.requests.SeerrUser
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ManageTest {
    private val server = MockWebServer()
    private val asked = ArrayList<Pair<String, String>>()
    private val answers = HashMap<String, MockResponse>()
    init {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val what = "${request.method} ${request.url.encodedPath}"
                synchronized(asked) { asked += what to request.body?.utf8().orEmpty() }
                return answers[what] ?: MockResponse(code = 404)
            }
        }
        server.start()
    }
    @After fun close() = server.close()
    private fun say(what: String, body: String = "", code: Int = 200) { answers[what] = MockResponse(code = code, body = body) }
    private fun admin(kind: ServerKind = ServerKind.EMBY): ServerAdmin {
        val address = server.url("/").toString()
        return ServerAdmin(Account(address, "s", "Home", "u1", "Ari", "t", kind), EmbyClient(address.toHttpUrl(), "t", Device("d", "Phone"), OkHttpClient(), kind))
    }
    private val lea = """{"Id":"u2","Name":"Lea","Policy":{"IsAdministrator":false,"IsDisabled":false,"SimultaneousStreamLimit":0,"EnableLiveTvAccess":true,"SomethingNew":{"A":[1,2]},"MaxParentalRating":null}}"""
    private fun user(text: String) = com.ari1008.tribune.data.EmbyJson.decodeFromString<ServerUser>(text)

    @Test fun `one change sends back the whole policy the server has now`() = runBlocking {
        // Another device turned live TV off since the list was read.
        say("GET /Users/u2", lea.replace("\"EnableLiveTvAccess\":true", "\"EnableLiveTvAccess\":false"))
        say("POST /Users/u2/Policy", code = 204)
        val changed = admin().limit(user(lea), 2)
        assertEquals(2, changed.streams)
        assertFalse(changed.allows(ServerUser.Permission.LIVE))
        val sent = Json.parseToJsonElement(asked.last().second).jsonObject
        val wanted = Json.parseToJsonElement(lea).jsonObject["Policy"]!!.jsonObject + mapOf("SimultaneousStreamLimit" to Json.parseToJsonElement("2"), "EnableLiveTvAccess" to Json.parseToJsonElement("false"))
        assertEquals(JsonObject(wanted), sent)
    }
    @Test fun `an administrator is never limited, even one made since`() {
        say("GET /Users/u2", lea.replace("\"IsAdministrator\":false", "\"IsAdministrator\":true"))
        assertThrows(ServerError.NotAllowed::class.java) { runBlocking { admin().disable(user(lea), true) } }
        say("GET /Users/u2", """{"Id":"u2","Name":"Lea"}""")
        assertThrows("no policy to send back", ServerError.NotAllowed::class.java) { runBlocking { admin().disable(user(lea), true) } }
        assertTrue(asked.none { it.first.startsWith("POST") })
        assertFalse(admin().canLimit(ServerUser("u1", "Ari")))
    }
    @Test fun `a new user whose password fails is not kept`() {
        say("POST /Users/New", lea); say("POST /Users/u2/Password", code = 500); say("DELETE /Users/u2", code = 204)
        assertThrows(ServerError.Http::class.java) { runBlocking { admin().add("Lea", "secret") } }
        assertEquals("DELETE /Users/u2", asked.last().first)
        assertThrows(IllegalArgumentException::class.java) { runBlocking { admin().add("Lea", "") } }
    }
    @Test fun `Jellyfin takes the name and the password at once`() = runBlocking {
        say("POST /Users/New", lea)
        admin(ServerKind.JELLYFIN).add("Lea", "secret")
        assertEquals(listOf("POST /Users/New" to """{"Name":"Lea","Password":"secret"}"""), asked)
        assertFalse(admin(ServerKind.JELLYFIN).limitsStreams)
    }
    @Test fun `only what plays now is told`() = runBlocking {
        say("GET /Sessions", """[{"Id":"1","UserName":"Lea","DeviceName":"iPad","NowPlayingItem":{"Name":"Pilot","SeriesName":"Show","RunTimeTicks":100},"PlayState":{"PositionTicks":25,"IsPaused":true}},{"Id":"2","UserName":"Ari","DeviceName":"TV"}]""")
        assertEquals(listOf(Watching("1", "Lea", "iPad", "Show · Pilot", 0.25f, true)), admin().watching())
    }
    @Test fun `limits and rights`() {
        assertEquals(listOf(1, 2, 3, 4, 5), ServerUser.limits(null)); assertEquals(listOf(1, 2, 3, 4, 5, 8), ServerUser.limits(8))
        assertNull(user(lea).streams); assertTrue(user(lea).allows(ServerUser.Permission.AWAY))
        assertTrue(SeerrUser(1, null, 2).canManageRequests); assertTrue(SeerrUser(1, null, 16 or 32).canManageRequests); assertFalse(SeerrUser(1, null, 32).canManageRequests)
    }
}
