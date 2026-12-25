// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.Device
import com.ari1008.tribune.data.DeviceProfile
import com.ari1008.tribune.data.DirectPlayProfile
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.PlaybackEvent
import com.ari1008.tribune.data.PlaybackInfoRequest
import com.ari1008.tribune.data.PlaybackReport
import com.ari1008.tribune.data.PlexConnection
import com.ari1008.tribune.data.PlexDevice
import com.ari1008.tribune.data.PlexError
import com.ari1008.tribune.data.PlexItem
import com.ari1008.tribune.data.PlexJson
import com.ari1008.tribune.data.PlexMapper
import com.ari1008.tribune.data.PlexMember
import com.ari1008.tribune.data.PlexRoute
import com.ari1008.tribune.data.PlexServer
import com.ari1008.tribune.data.PlexSignIn
import com.ari1008.tribune.data.PlexStream
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.data.SubtitleProfile
import com.ari1008.tribune.data.TranscodingProfile
import com.ari1008.tribune.downloads.Conversion
import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class PlexTest {
    private val web = MockWebServer()
    private val device = Device("d1", "Télé")
    private val asked = java.util.Collections.synchronizedList(mutableListOf<RecordedRequest>())
    private val answers = java.util.concurrent.ConcurrentHashMap<String, ArrayDeque<Pair<Int, String>>>()
    private fun answer(path: String, vararg bodies: String, code: Int = 200) { answers[path] = ArrayDeque(bodies.map { code to it }) }
    private fun box(inside: String) = """{"MediaContainer":{$inside}}"""

    @Before fun start() {
        web.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                asked += request
                val left = answers[request.url.encodedPath] ?: return MockResponse(code = 404)
                val (code, body) = synchronized(left) { if (left.size > 1) left.removeFirst() else left.first() }
                return MockResponse(code = code, body = body)
            }
        }
        web.start()
        answer("/identity", box(""""machineIdentifier":"m1""""))
        answer("/library/metadata/7", box(""""Metadata":[$FILM]"""))
        answer("/video/:/transcode/universal/decision", box(""""generalDecisionCode":1001"""))
    }
    @After fun stop() = web.close()

    private val address get() = "http://${web.hostName}:${web.port}"
    private val route = PlexRoute()
    private val http = OkHttpClient.Builder().addInterceptor(route).build()
    private fun account(url: String = address, token: String = "secret") = Account(url, "m1", "Salon", "u1", "Ana", token, ServerKind.PLEX, "tv")
    private fun server(account: Account = account(), locate: suspend (Account) -> Account? = { null }) = PlexServer(account, device, http, route, locate = locate)
    private val signIn get() = PlexSignIn(OkHttpClient(), OkHttpClient(), device, "$address/api/v2/".toHttpUrl(), waitMs = 1)
    private val profile = DeviceProfile(
        directPlayProfiles = listOf(DirectPlayProfile("Video", "mkv,mp4", "h264,hevc", "aac")), transcodingProfiles = listOf(TranscodingProfile(videoCodec = "h264,hevc", audioCodec = "aac")),
        codecProfiles = emptyList(), subtitleProfiles = listOf(SubtitleProfile("srt", "External")),
    )
    private fun ask(direct: Boolean = true, version: String? = null, text: Int? = null, sound: Int? = null, copy: Boolean? = null) =
        { user: String -> PlaybackInfoRequest(user, version, audioStreamIndex = sound, subtitleStreamIndex = text, enableDirectPlay = direct, allowVideoStreamCopy = copy, deviceProfile = profile) }

    // Signing in

    @Test fun `the code is asked about until it was typed`() = runBlocking {
        answer("/api/v2/pins", """{"id":5,"code":"abcd","authToken":null}""", code = 201)
        answer("/api/v2/pins/5", """{"id":5,"code":"abcd","authToken":null}""", """{"id":5,"code":"abcd","authToken":"tv"}""")
        val pin = signIn.code()
        assertEquals("abcd", pin.code)
        assertEquals("tv", signIn.approved(pin))
        // A header takes no accent.
        assertEquals("Tl", asked.first().headers["X-Plex-Device-Name"])
    }
    @Test fun `a code that ran out says so`() {
        assertThrows(ServerError.CodeExpired::class.java) { runBlocking { signIn.approved(com.ari1008.tribune.data.PlexPin(9, "x")) } }
    }
    @Test fun `a wrong PIN is told apart from a service that is down`() {
        answer("/api/v2/home/users/a/switch", "{}", code = 401)
        assertThrows(PlexError.WrongPin::class.java) { runBlocking { signIn.enter(PlexMember("a"), "0000", "tv") } }
        answer("/api/v2/home/users/a/switch", "", code = 503)
        assertThrows(PlexError.Unavailable::class.java) { runBlocking { signIn.enter(PlexMember("a"), "0000", "tv") } }
    }
    @Test fun `the people of the home are read in both forms`() = runBlocking {
        answer("/api/v2/home/users", """{"users":[{"uuid":"a","title":"Ana","protected":"1"}]}""", """[{"uuid":"a","title":"Ana","protected":false}]""")
        assertTrue(signIn.members("tv").single().hasPin)
        assertFalse(signIn.members("tv").single().hasPin)
    }
    @Test fun `only a server with the right name is kept, at the best address that answers`() = runBlocking {
        answer("/api/v2/user", """{"uuid":"u1","title":"Ana"}""")
        val salon = PlexDevice("Salon", "m1", "server", "secret", listOf(PlexConnection("http://127.0.0.1:1", "127.0.0.1", 1, local = true), PlexConnection(address)))
        assertEquals("$address/", signIn.account(salon, "tv").serverUrl)
        // No token before the server has said who it is.
        assertNull(asked.first { it.url.encodedPath == "/identity" }.headers["X-Plex-Token"])
        assertThrows(PlexError.ServerUnreachable::class.java) { runBlocking { signIn.account(salon.copy(clientIdentifier = "other"), "tv") } }
        Unit
    }
    @Test fun `at home comes first and the relay last`() {
        val all = PlexSignIn.addresses(PlexDevice(connections = listOf(
            PlexConnection("https://r.plex.direct:443", relay = true), PlexConnection("https://a.plex.direct:32400"), PlexConnection("https://h.plex.direct:32400", "192.168.1.2", local = true),
        ))).map { it.toString() }
        assertEquals(listOf("https://h.plex.direct:32400/", "http://192.168.1.2:32400/", "https://a.plex.direct:32400/", "https://r.plex.direct/"), all)
    }

    // The addresses the app keeps

    @Test fun `what is kept names neither the server nor the token`() {
        val title = PlexMapper.title(PlexJson.decodeFromString<PlexItem>(FILM))!!
        assertEquals("http://plex.invalid/library/metadata/7/thumb/1", title.poster!!.address)
        val real = PlexRoute.real(title.poster!!.sized(300).toHttpUrl(), PlexRoute.Way(PlexRoute.base("http://nas:32400/plex"), "secret"))
        assertEquals("/plex/photo/:/transcode", real.encodedPath)
        assertEquals("/library/metadata/7/thumb/1", real.queryParameter("url"))
        assertEquals("300" to "450", real.queryParameter("width") to real.queryParameter("height"))
        assertEquals("secret", real.queryParameter("X-Plex-Token"))
    }
    @Test fun `the pieces of a stream are found from the address the app knows`() {
        server(); answer("/video/start.m3u8", "x")
        http.newCall(Request.Builder().url(PlexRoute.address("video/start.m3u8?a=1")).build()).execute().use {
            assertEquals("plex.invalid", it.request.url.host)
            assertEquals("secret", asked.last().url.queryParameter("X-Plex-Token"))
            assertEquals("1", asked.last().url.queryParameter("a"))
        }
    }
    @Test fun `a server that moved is found again, once for all that failed`() = runBlocking {
        answer("/library/sections", box(""""Directory":[{"key":"1","type":"movie","title":"Films"},{"key":"3","type":"artist"}]"""))
        var searches = 0
        val moved = server(account("http://127.0.0.1:1")) { searches++; it.copy(serverUrl = address) }
        assertEquals(listOf("Films"), moved.libraries().map { it.name })
        moved.libraries()
        assertEquals(1, searches)
        assertEquals("$address/", route[PlexRoute.HOST]!!.base.toString())
    }
    @Test fun `a server that is off is not searched for at each request`() {
        var searches = 0
        val off = server(account("http://127.0.0.1:1")) { searches++; null }
        repeat(3) { assertThrows(ServerError.Unreachable::class.java) { runBlocking { off.libraries() } } }
        assertEquals(1, searches)
    }

    // Titles

    @Test fun `a series is watched when all its episodes are`() {
        fun series(seen: Int) = PlexMapper.title(PlexItem("1", "show", viewCount = 3, leafCount = 8, viewedLeafCount = seen))!!
        assertFalse(series(3).played); assertTrue(series(8).played)
    }
    @Test fun `more than three stars is a favourite`() {
        assertFalse(PlexMapper.title(PlexItem("1", "movie", userRating = 6.0))!!.favorite)
        assertTrue(PlexMapper.title(PlexItem("1", "movie", userRating = 8.0))!!.favorite)
    }
    @Test fun `an episode shows its series' poster and its own still`() {
        val it = PlexMapper.title(PlexItem("9", "episode", title = "La relève", index = 2, parentIndex = 1, parentRatingKey = "8", grandparentRatingKey = "7", grandparentTitle = "Le Phare", thumb = "/e", grandparentThumb = "/s"))!!
        assertEquals(listOf(Kind.EPISODE, "Le Phare", "7", "8", 1, 2), listOf(it.kind, it.headline, it.seriesId, it.seasonId, it.seasonNumber, it.number))
        assertTrue(it.poster!!.address.endsWith("/s")); assertTrue(it.still!!.address.endsWith("/e"))
    }
    @Test fun `markers, ids and versions are read`() = runBlocking {
        val film = PlexJson.decodeFromString<PlexItem>(FILM)
        assertEquals(listOf(SkipRange(1000, 5000, false), SkipRange(90000, 99000, true)), PlexMapper.skips(film))
        assertEquals(603 to "tt1", PlexMapper.ids(film).let { it.tmdb to it.imdb })
        val versions = PlexMapper.detail(film)!!.versions
        assertEquals(listOf("4K", "1080p"), versions.map { it.quality })
        assertEquals(listOf(true, false), versions.map { it.hdr })
        assertEquals("Film.2160p.mkv", server().identity(PlexMapper.title(film)!!)!!.fileName)
    }
    @Test fun `yes is written in three ways`() {
        for (yes in listOf("true", "1", "\"1\"")) assertTrue(PlexJson.decodeFromString<PlexStream>("""{"selected":$yes}""").isSelected)
        assertFalse(PlexJson.decodeFromString<PlexStream>("""{"selected":0}""").isSelected)
    }
    @Test fun `someone with no number is searched by name`() = runBlocking {
        answer("/hubs/search", box(""""Hub":[{"type":"actor","Directory":[{"id":49,"tag":"Lina Haddad"}]}]"""))
        answer("/library/all", box(""""Metadata":[$FILM]"""))
        assertEquals(listOf("7"), server().withPerson("actor=Lina Haddad").map { it.id }.distinct())
        assertTrue(asked.filter { it.url.encodedPath == "/library/all" }.all { it.url.queryParameter("actor") == "49" })
    }

    // Playback

    @Test fun `a file the device reads is read as it is, in the version chosen or the one that fits`() = runBlocking {
        val server = server()
        val info = server.playback("7", ask())
        assertEquals("72", info.mediaSources.single().id)
        assertEquals("http://plex.invalid/library/parts/720/1/file.mkv?X-Plex-Session-Identifier=${info.playSessionId}", server.fileUrl("7", info.mediaSources[0], info.playSessionId))
        // The 4K version has a sound this device can't read, and it was asked for by name.
        val forced = server.playback("7", ask(version = "71")).mediaSources.single()
        assertFalse(forced.supportsDirectPlay)
        assertTrue(forced.transcodingUrl!!.startsWith("/video/:/transcode/universal/start.m3u8?"))
        assertFalse("secret" in forced.transcodingUrl!!)
    }
    @Test fun `a conversion copies the picture unless a text goes into it`() = runBlocking {
        fun last() = asked.last { it.url.encodedPath.endsWith("decision") }.url
        server().playback("7", ask(version = "71"))
        assertEquals("1" to "none", last().queryParameter("directStream") to last().queryParameter("subtitles"))
        server().playback("7", ask(false, "72", text = 5))
        assertEquals("0" to "burn", last().queryParameter("directStream") to last().queryParameter("subtitles"))
        assertEquals("5", asked.last { it.method == "PUT" }.url.queryParameter("subtitleStreamID"))
        // The one beside the file is drawn by the app.
        server().playback("7", ask(false, "72", text = 6))
        assertEquals("none", last().queryParameter("subtitles"))
        server().playback("7", ask(false, "72", text = -1, sound = 4))
        assertEquals("4", asked.last { it.url.queryParameter("audioStreamID") != null }.url.queryParameter("audioStreamID"))
        assertEquals("0", asked.last { it.url.queryParameter("subtitleStreamID") != null }.url.queryParameter("subtitleStreamID"))
    }
    @Test fun `a conversion the server refuses is told`() {
        answer("/video/:/transcode/universal/decision", box(""""generalDecisionCode":2000,"transcodeDecisionCode":4005"""))
        assertThrows(ServerError.NotPlayable::class.java) { runBlocking { server().playback("7", ask(false)) } }
    }
    @Test fun `the server hears where it is in milliseconds`() = runBlocking {
        answer("/:/timeline", "{}")
        server().report(PlaybackEvent.STOPPED, PlaybackReport("7", "72", "s", 50_000 * 10_000L, false, playMethod = "DirectPlay"))
        val url = asked.last().url
        assertEquals(listOf("stopped", "50000", "s"), listOf("state", "time", "X-Plex-Session-Identifier").map(url::queryParameter))
        assertEquals("secret", asked.last().headers["X-Plex-Token"])
    }
    @Test fun `a download left for later finds its file again`() = runBlocking {
        val downloads = server().downloads
        downloads.ready("7", "72")
        assertEquals("http://plex.invalid/library/parts/720/1/file.mkv?download=1", downloads.original("7", "72").build().url.toString())
    }

    @Test fun aSmallerFileGoesThroughPlexsOwnQueue() = runBlocking {
        val downloads = server().downloads
        answer("/downloadQueue", box(""""DownloadQueue":[{"id":3}]"""))
        answer("/downloadQueue/3/items", box(""""DownloadQueueItem":[{"id":8,"key":"/library/metadata/7","status":"error"},{"id":9,"key":"/library/metadata/70","status":"waiting"}]"""))
        answer("/downloadQueue/3/add", box(""""AddedQueueItems":[{"id":10}]"""))
        assertEquals(Conversion("3", "10"), downloads.convert("7", "72", 4000))
        val add = asked.last()
        assertEquals("POST", add.method)
        assertEquals("/library/metadata/7", add.url.queryParameter("keys"))
        assertEquals("4000", add.url.queryParameter("maxVideoBitrate"))
        assertEquals("1", add.url.queryParameter("mediaIndex"))
        assertTrue("hevc" in add.headers["X-Plex-Client-Profile-Extra"]!!)
        // An answer that got lost must not make the server work twice.
        answer("/downloadQueue/3/items", box(""""DownloadQueueItem":[{"id":10,"key":"/library/metadata/7","status":"processing"}]"""))
        assertEquals(Conversion("3", "10"), downloads.convert("7", "72", 4000))
        assertEquals("/downloadQueue/3/items", asked.last().url.encodedPath)
    }

    @Test fun plexSaysHowFarAConversionIs() = runBlocking {
        val downloads = server().downloads
        val conversion = Conversion("3", "10")
        fun now(status: String, more: String = "") = answer("/downloadQueue/3/items/10", box(""""DownloadQueueItem":[{"id":10,"status":"$status"$more}]"""))
        now("deciding"); assertEquals(0, downloads.progress(conversion))
        now("processing", ""","TranscodeSession":{"progress":41.7}"""); assertEquals(41, downloads.progress(conversion))
        now("available"); assertNull(downloads.progress(conversion))
        now("error"); assertThrows(ServerError.NotPlayable::class.java) { runBlocking { downloads.progress(conversion) } }
        assertEquals("http://plex.invalid/downloadQueue/3/item/10/media", downloads.converted(conversion).build().url.toString())
        answer("/downloadQueue/3/items/10", ""); downloads.forget(conversion)
        assertEquals("DELETE", asked.last().method)
    }

    @Test fun withoutAPlexPassNothingIsConverted() = runBlocking {
        answer("/downloadQueue", box(""""DownloadQueue":[{"id":3}]""")); answer("/downloadQueue/3/items", box(""))
        answer("/downloadQueue/3/add", "", code = 403)
        assertNull(server().downloads.convert("7", "72", 4000))
    }

    private companion object {
        const val FILM = """{"ratingKey":"7","type":"movie","title":"Film","year":2020,"thumb":"/library/metadata/7/thumb/1","duration":100000,"Guid":[{"id":"imdb://tt1"},{"id":"tmdb://603"}],
            "Marker":[{"type":"credits","startTimeOffset":90000,"endTimeOffset":99000},{"type":"intro","startTimeOffset":1000,"endTimeOffset":5000},{"type":"bookmark","startTimeOffset":1,"endTimeOffset":2}],
            "Media":[{"id":71,"width":3840,"height":1600,"container":"mkv","Part":[{"id":710,"key":"/library/parts/710/1/file.mkv","file":"/f/Film.2160p.mkv","container":"mkv","Stream":[
                {"id":1,"streamType":1,"codec":"hevc","width":3840,"DOVIPresent":true},{"id":2,"streamType":2,"codec":"truehd","selected":true}]}]},
              {"id":72,"width":1920,"height":800,"container":"mkv","Part":[{"id":720,"key":"/library/parts/720/1/file.mkv","file":"/f/Film.1080p.mkv","container":"mkv","Stream":[
                {"id":3,"streamType":1,"codec":"h264","width":1920},{"id":4,"streamType":2,"codec":"aac","selected":true},{"id":5,"streamType":3,"codec":"srt"},{"id":6,"streamType":3,"codec":"srt","key":"/library/streams/6"}]}]}]}"""
    }
}
