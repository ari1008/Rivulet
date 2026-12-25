package com.ari1008.tribune

import com.ari1008.tribune.data.playable
import com.ari1008.tribune.data.ConnectError
import com.ari1008.tribune.data.Device
import com.ari1008.tribune.data.EmbyClient
import com.ari1008.tribune.data.EmbyItem
import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.data.EmbySignIn
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.data.TitleMapper
import kotlinx.coroutines.runBlocking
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
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The rules of Emby that are easy to break, against a server that answers what a real one was seen to answer. */
class EmbyTest {
    private val web = MockWebServer()
    private val http = OkHttpClient()
    private val device = Device("d1", "Télé du salon")
    private val asked = java.util.Collections.synchronizedList(mutableListOf<RecordedRequest>())
    private val answers = mutableMapOf<String, Pair<Int, String>>()

    @Before fun start() {
        web.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                asked += request
                val (code, body) = answers[request.url.encodedPath] ?: (404 to "")
                return MockResponse(code = code, body = body)
            }
        }
        web.start()
        answers["/System/Info/Public"] = 200 to """{"Id":"s1","ServerName":"Salon","Version":"4.9.5.0"}"""
    }

    @After fun stop() = web.close()

    private val signIn get() = EmbySignIn(http, device, web.url("/service/"))
    private val address get() = "http://${web.hostName}:${web.port}"
    private inline fun <reified E : Throwable> refuses(crossinline what: suspend () -> Unit): E {
        val error = runCatching { runBlocking { what() } }.exceptionOrNull()
        assertTrue("got $error", error is E)
        return error as E
    }

    // Addresses

    @Test fun `an address is tried as people type it`() {
        fun tries(text: String) = EmbyClient.candidates(text).map { it.toString() }
        assertEquals(listOf("http://192.168.1.20:8096/", "https://192.168.1.20:8096/"), tries(" 192.168.1.20:8096 "))
        assertEquals(listOf("https://emby.example.org/", "http://emby.example.org:8096/", "http://emby.example.org/"), tries("emby.example.org"))
        assertEquals(listOf("http://nas:8096/"), tries("http://nas:8096/web/index.html#!/home"))
        assertEquals(listOf("https://example.org/emby"), tries("https://example.org/emby/"))
        assertEquals(emptyList<String>(), tries("  "))
    }

    @Test fun `the path typed is kept and emby is never added`() {
        val client = EmbyClient("https://example.org/media".toHttpUrl(), "t", device, http)
        assertEquals("https://example.org/media/Users/u/Views", client.url("Users/u/Views").toString())
        assertEquals("https://example.org/media/videos/1/master.m3u8?a=b", client.resolve("/videos/1/master.m3u8?a=b"))
    }

    @Test fun `versions`() {
        assertTrue(EmbyClient.isEmbyVersion("4.8.11.0")); assertFalse(EmbyClient.isEmbyVersion("10.10.3"))
        assertTrue(EmbyClient.isSupported("4.10.0.1")); assertFalse(EmbyClient.isSupported("4.8.9.0"))
    }

    // Signing in

    @Test fun `a name and password`() {
        answers["/Users/AuthenticateByName"] = 200 to """{"AccessToken":"tok","ServerId":"s1","User":{"Id":"u1","Name":"Ana"}}"""
        val account = runBlocking { signIn.withPassword(address, "ana ", "p") }
        assertEquals(listOf("s1", "Salon", "u1", "Ana", "tok"), listOf(account.serverId, account.serverName, account.userId, account.userName, account.token))
        val header = asked.last().headers["Authorization"]!!
        assertTrue(header.startsWith("MediaBrowser ") && "T%C3%A9l%C3%A9%20du%20salon" in header)
        assertNull(asked.last().headers["X-Emby-Token"])
    }

    @Test fun `no password is sent to another server, nor to an old one`() {
        answers["/System/Info/Public"] = 200 to """{"Id":"j","Version":"12.1"}"""
        refuses<ServerError.NotEmby> { signIn.withPassword(address, "a", "p") }
        answers["/System/Info/Public"] = 200 to """{"Id":"j","Version":"10.9.11","ProductName":"Jellyfin Server"}"""
        refuses<ServerError.TooOld> { signIn.withPassword(address, "a", "p") }
        answers["/System/Info/Public"] = 200 to """{"Id":"s1","Version":"4.7.0.0"}"""
        refuses<ServerError.TooOld> { signIn.withPassword(address, "a", "p") }
        assertTrue(asked.none { it.method == "POST" })
    }

    @Test fun `a wrong password is asked once`() {
        answers["/Users/AuthenticateByName"] = 401 to "Invalid username or password entered."
        refuses<ServerError.WrongPassword> { signIn.withPassword(address, "a", "p") }
        assertEquals(1, asked.count { it.method == "POST" })
    }

    @Test fun `Emby Connect`() {
        answers["/service/user/authenticate"] = 200 to """{"AccessToken":"ct","User":{"Id":9}}"""
        answers["/service/servers"] = 200 to """[{"SystemId":"s1","Name":"Maison","AccessKey":"key","Url":"$address"},{"Name":"sans clé"}]"""
        answers["/Connect/Exchange"] = 200 to """{"LocalUserId":"u1","AccessToken":"tok"}"""
        answers["/Users/u1"] = 200 to """{"Id":"u1","Name":"Ana"}"""
        val server = runBlocking { signIn.connectServers("a@example.org", "p") }.single()
        val account = runBlocking { signIn.withConnect(server) }
        assertEquals("tok" to "Ana", account.token to account.userName)
        assertEquals("key", asked.first { it.url.encodedPath == "/Connect/Exchange" }.headers["X-Emby-Token"])
    }

    @Test fun `the Connect key only goes to the server it is for`() {
        answers["/service/user/authenticate"] = 200 to """{"AccessToken":"ct","User":{"Id":"9"}}"""
        answers["/service/servers"] = 200 to """[{"SystemId":"another","Name":"Maison","AccessKey":"key","LocalAddress":"$address"}]"""
        val server = runBlocking { signIn.connectServers("a", "p") }.single()
        refuses<ConnectError.ServerUnreachable> { signIn.withConnect(server) }
        assertTrue(asked.none { it.url.encodedPath == "/Connect/Exchange" })
    }

    @Test fun `an unknown Connect account is a wrong password`() {
        refuses<ConnectError.WrongPassword> { signIn.connectServers("a", "p") }
    }

    // What the server lists

    private fun server() = EmbyServer(Account("$address/", "s1", "Salon", "u1", "Ana", "tok"), device, http)
    private fun item(json: String) = TitleMapper(EmbyClient("http://nas".toHttpUrl(), "tok", device, http)).title(EmbyJson.decodeFromString<EmbyItem>(json))

    @Test fun `an episode shows its series`() {
        val e = item("""{"Id":7,"Name":"Pilote","Type":"Episode","SeriesId":3,"SeriesName":"Phare","SeriesPrimaryImageTag":"p","IndexNumber":1,"ParentIndexNumber":2,
            "RunTimeTicks":1200000000,"ImageTags":{"Primary":"s"},"UserData":{"PlaybackPositionTicks":300000000,"Played":false},"Unknown":{"a":1}}""")
        assertEquals(listOf("7", "Phare", 2, 1), listOf(e.id, e.headline, e.seasonNumber, e.number))
        assertEquals(0.25f, e.progress); assertEquals(90_000L, e.remainingMs)
        assertEquals("http://nas/Items/3/Images/Primary?Tag=p&MaxWidth=320&Quality=90", e.poster!!.sized(320))
        assertEquals("http://nas/Items/7/Images/Primary?Tag=s&MaxWidth=320&Quality=90", e.still!!.sized(320))
    }

    @Test fun `only marked chapters are skipped`() {
        val i = EmbyJson.decodeFromString<EmbyItem>("""{"Id":"1","Name":"x","RunTimeTicks":1000000000,"Chapters":[{"StartPositionTicks":0,"Name":"Intro"},
            {"StartPositionTicks":50000000,"MarkerType":"IntroStart"},{"StartPositionTicks":300000000,"MarkerType":"IntroEnd"},{"StartPositionTicks":900000000,"MarkerType":"CreditsStart"}]}""")
        assertEquals(listOf(SkipRange(5_000, 30_000, false), SkipRange(90_000, 100_000, true)), TitleMapper(EmbyClient("http://nas".toHttpUrl(), null, device, http)).skips(i))
    }

    @Test fun `continue watching asks for video, and a failed row is only left out`() {
        answers["/Users/u1/Views"] = 200 to """{"Items":[{"Id":"1","Name":"Films","CollectionType":"movies"},{"Id":"2","Name":"Musique","CollectionType":"music"}]}"""
        answers["/Users/u1/Items/Resume"] = 200 to """{"Items":[{"Id":"5","Name":"Film","Type":"Movie"}],"TotalRecordCount":1}"""
        val home = runBlocking { server().home() }
        assertEquals(listOf("5"), home.resume.map { it.id }); assertEquals(1, home.libraries.size); assertTrue(home.rows.isEmpty())
        assertEquals("Video", asked.first { it.url.encodedPath.endsWith("Resume") }.url.queryParameter("MediaTypes"))
    }

    @Test fun `episodes without a file are hidden unless that hides them all`() {
        answers["/Shows/3/Episodes"] = 200 to """{"Items":[{"Id":"a","Name":"1","Type":"Episode"},{"Id":"b","Name":"2","Type":"Episode","LocationType":"Virtual"}]}"""
        assertEquals(listOf("a"), runBlocking { server().episodes("3") }.map { it.id })
        answers["/Shows/3/Episodes"] = 200 to """{"Items":[{"Id":"b","Name":"2","Type":"Episode","LocationType":"Virtual"}]}"""
        assertEquals(listOf("b"), runBlocking { server().episodes("3") }.map { it.id })
    }

    @Test fun `playing a series starts the episode to go on with`() {
        answers["/Users/u1/Items/3"] = 200 to """{"Id":"3","Name":"Show","Type":"Series"}"""
        answers["/Shows/NextUp"] = 200 to """{"Items":[{"Id":"e","Name":"Two","Type":"Episode"}]}"""
        answers["/Users/u1/Items/e"] = 200 to """{"Id":"e","Name":"Two","Type":"Episode","UserData":{"PlaybackPositionTicks":50000000}}"""
        val title = runBlocking { server().playable("3") }
        assertEquals("e", title.id); assertEquals(5_000L, title.positionMs)
    }

    @Test fun `a lost session is told apart from a server that is off`() {
        answers["/Users/u1/Views"] = 401 to ""
        refuses<ServerError.SignedOut> { server().libraries() }
        val gone = server(); web.close()
        refuses<ServerError.Unreachable> { gone.libraries() }
    }

    @Test fun `no error says the address or the token`() {
        answers["/Users/u1/Views"] = 500 to "boom tok"
        val error = refuses<ServerError.Http> { server().libraries() }
        assertFalse("tok" in error.toString()); assertFalse(web.hostName in error.toString())
    }
}
