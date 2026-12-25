// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.Device
import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.data.EmbySignIn
import com.ari1008.tribune.data.EmbySource
import com.ari1008.tribune.data.EmbyStream
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.SkipRange
import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** What Jellyfin does differently from Emby. */
class JellyfinTest {
    private val web = MockWebServer()
    private val device = Device("d1", "TV")
    private val asked = java.util.Collections.synchronizedList(mutableListOf<RecordedRequest>())
    private val answers = mutableMapOf<String, ArrayDeque<Pair<Int, String>>>()
    private fun answer(path: String, vararg bodies: String, code: Int = 200) { answers[path] = ArrayDeque(bodies.map { code to it }) }

    @Before fun start() {
        web.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                asked += request
                val left = answers[request.url.encodedPath] ?: return MockResponse(code = 404)
                val (code, body) = if (left.size > 1) left.removeFirst() else left.first()
                return MockResponse(code = code, body = body)
            }
        }
        web.start()
        answer("/System/Info/Public", """{"Id":"j","ServerName":"Salon","Version":"10.10.7","ProductName":"Jellyfin Server"}""")
    }
    @After fun stop() = web.close()

    private val address get() = "http://${web.hostName}:${web.port}"
    private val signIn get() = EmbySignIn(OkHttpClient(), device, quickConnectWaitMs = 1)
    private val server get() = EmbyServer(Account(address, "j", "Salon", "u1", "ana", "secret", ServerKind.JELLYFIN), device, OkHttpClient())

    @Test fun `the make is read before the password is sent`() {
        answer("/Users/AuthenticateByName", """{"AccessToken":"t","ServerId":"j","User":{"Id":"u1","Name":"ana"}}""")
        assertEquals(ServerKind.JELLYFIN, runBlocking { signIn.withPassword(address, "ana", "p") }.kind)
    }
    @Test fun `an account kept before Jellyfin existed here is Emby's`() {
        assertEquals(ServerKind.EMBY, EmbyJson.decodeFromString<Account>("""{"ServerUrl":"http://a/","ServerId":"s","ServerName":"n","UserId":"u","UserName":"a","Token":"t"}""").kind)
    }
    @Test fun `Quick Connect waits until the code is approved`() {
        answer("/QuickConnect/Initiate", """{"Secret":"s3","Code":"123456"}""")
        answer("/QuickConnect/Connect", """{"Authenticated":false}""", """{"Authenticated":true}""")
        answer("/Users/AuthenticateWithQuickConnect", """{"AccessToken":"t","ServerId":"j","User":{"Id":"u1","Name":"ana"}}""")
        var code = ""
        assertEquals("ana", runBlocking { signIn.withQuickConnect(address) { code = it } }.userName)
        assertEquals("123456", code)
        assertEquals(2, asked.count { it.url.encodedPath == "/QuickConnect/Connect" })
    }
    @Test fun `Quick Connect turned off is said so`() {
        answer("/QuickConnect/Initiate", "", code = 401)
        assertThrows(ServerError.NoQuickConnect::class.java) { runBlocking { signIn.withQuickConnect(address) {} } }
    }

    @Test fun `continue watching is made of what is begun and what comes next`() {
        answer("/UserViews", """{"Items":[{"Id":"L","Name":"Séries","CollectionType":"tvshows"}]}""")
        answer("/UserItems/Resume", """{"Items":[{"Id":"e1","Type":"Episode"}]}""")
        answer("/Shows/NextUp", """{"Items":[{"Id":"e1","Type":"Episode"},{"Id":"e9","Type":"Episode"}]}""")
        answer("/Items/Latest", """[{"Id":"s1","Type":"Series"}]""")
        val home = runBlocking { server.home() }
        assertEquals(listOf("e1", "e9"), home.resume.map { it.id })
        assertEquals(listOf("s1"), home.rows.single().titles.map { it.id })
        assertTrue(asked.none { it.url.encodedPath.startsWith("/Users/") })
    }
    @Test fun `intros and credits come from the segments`() {
        answer("/MediaSegments/m", """{"Items":[{"Type":"Outro","StartTicks":900000000,"EndTicks":1000000000},{"Type":"Intro","StartTicks":10000000,"EndTicks":300000000},{"Type":"Commercial","StartTicks":1,"EndTicks":9}]}""")
        assertEquals(listOf(SkipRange(1000, 30_000, false), SkipRange(90_000, 100_000, true)), runBlocking { server.skips("m") })
    }
    @Test fun `the token has Jellyfin's name in the address and a download has none`() {
        val url = server.fileUrl("m", EmbySource(id = "m"), "p1")
        assertTrue(url.contains("ApiKey=secret")); assertFalse(url.contains("api_key"))
        assertEquals("$address/Items/v2/Download", server.downloads.original("m", "v2").build().url.toString())
    }
    @Test fun `a smaller file comes in pieces`() = runBlocking {
        assertTrue(server.downloads.convertsInPieces)
        answer("/Items/m/PlaybackInfo", """{"MediaSources":[{"Id":"v2","TranscodingUrl":"/videos/m/master.m3u8?ApiKey=t&PlaySessionId=s"}],"PlaySessionId":"s"}""")
        answer("/videos/m/master.m3u8", "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8?ApiKey=t\n")
        answer("/videos/m/main.m3u8", "#EXTM3U\n#EXTINF:6, nodesc\nhls1/main/0.ts?ApiKey=t&runtimeTicks=0\n#EXTINF:2, nodesc\nhls1/main/1.ts?ApiKey=t&runtimeTicks=60000000\n#EXT-X-ENDLIST\n")
        val pieces = server.downloads.pieces("m", "v2", 4000)!!
        val body = asked.first { it.url.encodedPath.endsWith("PlaybackInfo") }.body!!.utf8()
        for (wanted in listOf(""""MaxStreamingBitrate":4000000""", """"EnableDirectPlay":false""", """"AllowVideoStreamCopy":false""", """"MediaSourceId":"v2"""")) assertTrue(wanted, wanted in body)
        assertEquals(listOf("/videos/m/hls1/main/0.ts", "/videos/m/hls1/main/1.ts"), pieces.all.map { it.build().url.encodedPath })
        answer("/Videos/ActiveEncodings", ""); pieces.close()
        assertEquals("s", asked.last().url.queryParameter("PlaySessionId"))
        // An account that may not convert is given no address.
        answer("/Items/m/PlaybackInfo", """{"MediaSources":[{"Id":"v2"}],"PlaySessionId":"s"}""")
        assertEquals(null, server.downloads.pieces("m", "v2", 4000))
    }
    @Test fun `the texts inside a film are kept beside its smaller copy`() {
        val source = EmbySource(id = "v2", mediaStreams = listOf(EmbyStream(2, "Subtitle", isTextSubtitleStream = true), EmbyStream(3, "Subtitle"), EmbyStream(4, "Subtitle", isExternal = true, isTextSubtitleStream = true)))
        assertEquals(listOf(2, 4), server.downloads.besides(source, true).map { it.index })
        assertEquals(listOf(4), server.downloads.besides(source, false).map { it.index })
    }
}
