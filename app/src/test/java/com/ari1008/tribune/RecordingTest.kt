// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.live.Programme
import com.ari1008.tribune.player.PictureWatch
import com.ari1008.tribune.recording.CaptureStopped
import com.ari1008.tribune.recording.ChannelRef
import com.ari1008.tribune.recording.Dispatcharr
import com.ari1008.tribune.recording.DispatcharrError
import com.ari1008.tribune.recording.DispatcharrLink
import com.ari1008.tribune.recording.HlsList
import com.ari1008.tribune.recording.LiveCapture
import com.ari1008.tribune.recording.MINUTE_MS
import com.ari1008.tribune.recording.Recording
import com.ari1008.tribune.recording.RecordingPlan
import com.ari1008.tribune.recording.RecordingRules
import com.ari1008.tribune.recording.RecordingState
import com.ari1008.tribune.recording.RecordingTrouble
import com.ari1008.tribune.recording.ServerRecording
import com.ari1008.tribune.recording.Window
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
import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.concurrent.atomic.AtomicInteger

class RecordingTest {
    private val paris = ZoneId.of("Europe/Paris")
    private val channel = ChannelRef("xc101", "Demo")
    private fun at(text: String) = LocalDateTime.parse(text).atZone(paris).toInstant().toEpochMilli()
    private fun plan(id: String, start: Long, minutes: Int = 60, days: Set<Int> = emptySet(), early: Int = 0, late: Int = 0, done: Long? = null) =
        RecordingPlan(id, channel, id, start, minutes, days, early, late, done)

    // When

    @Test fun `once, with its margins, then never`() {
        val start = at("2026-12-25T20:00")
        val plan = plan("a", start, early = 2, late = 5)
        val window = plan.window(start - 1, paris)!!
        assertEquals(Window(start - 2 * MINUTE_MS, start + 65 * MINUTE_MS), window)
        assertEquals(Window(start, start + 60 * MINUTE_MS), plan.core(window))
        assertNull(plan.window(start + 65 * MINUTE_MS, paris))
    }

    @Test fun `every week, at the same time once the clocks change`() {
        // The clocks go forward on Sunday, March 29.
        val plan = plan("a", at("2026-03-27T20:00"), days = setOf(5, 1))
        assertEquals(at("2026-03-27T20:00"), plan.window(at("2026-03-26T12:00"), paris)!!.start)
        assertEquals(at("2026-03-30T20:00"), plan.window(at("2026-03-28T12:00"), paris)!!.start)
        assertEquals(at("2026-04-03T20:00"), plan.window(at("2026-03-30T21:00"), paris)!!.start)
    }

    @Test fun `one that crosses midnight is still on after it`() {
        val plan = plan("a", at("2026-12-25T23:30"), days = setOf(5))
        assertEquals(at("2026-12-25T23:30"), plan.window(at("2026-12-26T00:10"), paris)!!.start)
        assertEquals(at("2027-01-01T23:30"), plan.copy(done = at("2026-12-25T23:30")).window(at("2026-12-26T00:10"), paris)!!.start)
    }

    @Test fun `with one stream a margin gives way to the next programme`() {
        val first = plan("a", at("2026-12-25T20:00"), late = 5); val next = plan("b", at("2026-12-25T21:00"), early = 5)
        val now = at("2026-12-25T12:00")
        val one = RecordingRules.windows(listOf(first, next), now, oneStream = true, paris)
        assertEquals(at("2026-12-25T21:00"), one[first]!!.end)
        assertEquals(at("2026-12-25T21:00"), one[next]!!.start)
        val two = RecordingRules.windows(listOf(first, next), now, oneStream = false, paris)
        assertEquals(at("2026-12-25T21:05"), two[first]!!.end)
        assertTrue(RecordingRules.overlap(two[first]!!, listOf(two[next]!!)))
        assertFalse(RecordingRules.overlap(one[first]!!, listOf(one[next]!!)))
    }

    @Test fun `what a closed app leaves`() {
        val running = Recording("r", "a", channel, "T", 0, 10, RecordingState.RECORDING)
        assertEquals(RecordingState.CUT, RecordingRules.reopened(running, 100, 5).state)
        assertEquals(RecordingState.FAILED, RecordingRules.reopened(running, 0, 5).state)
        val plan = plan("a", 0)
        assertEquals(RecordingTrouble.MISSED, RecordingRules.missed(listOf(plan), emptyList(), 61 * MINUTE_MS).single().trouble)
        assertTrue(RecordingRules.missed(listOf(plan), listOf(running), 61 * MINUTE_MS).isEmpty())
        assertTrue(RecordingRules.missed(listOf(plan), emptyList(), MINUTE_MS).isEmpty())
    }

    // The stream

    @Test fun `a playlist of pieces`() {
        val list = HlsList.read("#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXT-X-MEDIA-SEQUENCE:7\n#EXTINF:4,\na.ts\n#EXTINF:4,\n/x/b.ts\n", "http://tv.example/live/1.m3u8".toHttpUrl()) as HlsList.Media
        assertEquals(listOf(7L, 8L), list.segments.map { it.sequence })
        assertEquals("http://tv.example/x/b.ts", list.segments[1].url.toString())
        assertFalse(list.isEncrypted); assertFalse(list.hasEnded)
    }

    @Test fun `the best quality comes first`() {
        val list = HlsList.read("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100,CODECS=\"a,b\"\nlow.m3u8\n#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=1,BANDWIDTH=900\nhigh.m3u8", "http://tv.example/".toHttpUrl()) as HlsList.Master
        assertEquals("http://tv.example/high.m3u8", list.streams.first().toString())
        assertNull(HlsList.read("<html>", "http://tv.example/".toHttpUrl()))
    }

    private fun serve(answer: (String, Int) -> MockResponse, test: (MockWebServer) -> Unit) = MockWebServer().use { server ->
        val asked = HashMap<String, AtomicInteger>()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse { val path = request.url.encodedPath; return answer(path, synchronized(asked) { asked.getOrPut(path) { AtomicInteger() } }.getAndIncrement()) }
        }
        server.start()
        test(server)
    }
    private fun bytes(vararg pieces: ByteArray) = MockResponse.Builder().body(Buffer().apply { pieces.forEach { write(it) } }).build()
    private fun words(text: String) = MockResponse.Builder().body(text).build()
    private val packet = ByteArray(188) { if (it == 0) 0x47 else 1 }

    /** Time goes by each time it is asked for, so that nothing waits. */
    private fun capture(server: MockWebServer, path: String, turns: Int, waits: List<Long> = listOf(1, 1)): ByteArray {
        val file = File.createTempFile("capture", ".ts")
        var turn = 0L
        try { runBlocking { LiveCapture(OkHttpClient(), emptyMap(), { turn++ }, waits).record(server.url(path).toString(), file, { turns.toLong() }) { } }; return file.readBytes() } finally { file.delete() }
    }

    @Test fun `a dropped channel is joined again in the same file`() = serve({ _, n -> if (n == 1) MockResponse.Builder().code(502).build() else bytes(packet) }) { server ->
        val file = capture(server, "/live/1.ts", 40)
        assertTrue(server.requestCount >= 3)
        assertEquals(0, file.size % 188)
        assertArrayEquals(packet, file.copyOf(188))
    }

    @Test fun `a page of words is no channel`() = serve({ _, _ -> words("<html>limit reached</html>") }) { server ->
        assertEquals(RecordingTrouble.REFUSED, assertThrows(CaptureStopped::class.java) { capture(server, "/live/1.ts", 500) }.trouble)
    }

    @Test fun `each piece of a playlist is written once`() = serve({ path, n ->
        if (path.endsWith("m3u8")) words("#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:$n\n" + (n..n + 1).joinToString("") { "#EXTINF:1,\n$it.ts\n" } + if (n == 2) "#EXT-X-ENDLIST" else "")
        else bytes(byteArrayOf(path.removePrefix("/").removeSuffix(".ts").toByte()))
    }) { server -> assertArrayEquals(byteArrayOf(1, 2, 3), capture(server, "/1.m3u8", 14).copyOf(3)) }

    @Test fun `an encrypted channel says so`() = serve({ _, _ -> words("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n#EXTINF:1,\n1.ts") }) { server ->
        assertEquals(RecordingTrouble.ENCRYPTED, assertThrows(CaptureStopped::class.java) { capture(server, "/1.m3u8", 500) }.trouble)
    }

    @Test fun `a picture that stops moving is told once`() {
        val watch = PictureWatch(limitMs = 6, restMs = 20)
        assertFalse(watch.isFrozen(0, 0)); assertFalse(watch.isFrozen(0, 100))
        assertFalse(watch.isFrozen(5, 101)); assertFalse(watch.isFrozen(5, 106))
        assertTrue(watch.isFrozen(5, 107)); assertFalse(watch.isFrozen(5, 114))
        assertFalse(watch.isFrozen(null, 200)); assertFalse(watch.isFrozen(5, 201))
        assertTrue(watch.isFrozen(5, 207))
    }

    // Dispatcharr

    @Test fun `an address in every shape`() {
        assertEquals("http://192.168.1.20:9191/", DispatcharrLink.address(" 192.168.1.20:9191 "))
        assertEquals("http://mac:9191/", DispatcharrLink.address("http://mac:9191/output/m3u?x=1"))
        assertEquals("https://tv.example/dvr", DispatcharrLink.address("https://tv.example/dvr/"))
    }

    @Test fun `the provider's number of a stream`() {
        assertEquals(123, Dispatcharr.streamNumber("http://tv.example/live/me/secret/123.ts"))
        assertEquals(123, Dispatcharr.streamNumber("http://tv.example/me/secret/123"))
        assertNull(Dispatcharr.streamNumber("http://tv.example/channel.m3u8"))
    }

    private fun state(more: String, now: String = "2026-12-25T22:00:00Z"): ServerRecording.State = Dispatcharr.recording(
        Json.parseToJsonElement("""{"id":1,"channel":"11","start_time":"2026-12-25T20:00:00Z","end_time":"2026-12-25T21:00:00Z","custom_properties":{$more}}""").jsonObject, emptyList(), Dispatcharr.time(now)!!,
    )!!.state

    @Test fun `where a recording is at`() {
        assertEquals(ServerRecording.State.TO_COME, state("", "2026-12-25T19:00:00Z"))
        assertEquals(ServerRecording.State.RUNNING, state("\"status\":\"recording\"", "2026-12-25T20:10:00Z"))
        assertEquals(ServerRecording.State.READY, state("\"status\":\"completed\",\"remux_success\":true"))
        assertEquals(ServerRecording.State.PREPARING, state("\"status\":\"completed\"", "2026-12-25T21:10:00Z"))
        assertEquals(ServerRecording.State.FAILED, state("\"status\":\"completed\""))
        assertEquals(ServerRecording.State.FAILED, state("\"status\":\"interrupted\",\"remux_success\":false"))
        assertEquals(ServerRecording.State.FAILED, state(""))
    }

    @Test fun `a recording is asked for on the channel that has the stream`() = serve({ path, _ -> when (path) {
        "/api/channels/streams/" -> words("""{"results":[{"id":1,"name":"Demo","url":"http://p/live/me/secret/100.ts"},{"id":2,"name":"Demo","url":"http://p/live/me/secret/101.ts"}]}""")
        "/api/channels/channels/" -> words("""[{"id":10,"streams":[1]},{"id":11,"name":"Demo","epg_data_id":4,"streams":[2]}]""")
        else -> words("{}")
    } }) { server ->
        val client = Dispatcharr(DispatcharrLink(server.url("/").toString(), "k"), OkHttpClient())
        runBlocking {
            assertEquals(11, client.channel(101, "Demo", null, creating = false)!!.id)
            client.record(11, 1_000, 61_000, "xc101", Programme(0, 60_000, "Film"), "demo.fr")
        }
        val sent = generateSequence { if (server.requestCount > 0) server.takeRequest(1, java.util.concurrent.TimeUnit.MILLISECONDS) else null }.toList()
        assertTrue(sent.all { it.headers["X-API-Key"] == "k" && "k" !in it.url.queryParameterNames })
        val body = Json.parseToJsonElement(sent.last().body!!.utf8()) as JsonObject
        assertEquals("\"11\"", body["channel"].toString())
        assertEquals("\"1970-01-01T00:00:01Z\"", body["start_time"].toString())
    }

    @Test fun `what is refused says why`() {
        fun error(code: Int, body: String = "") = serveOne(code, body)
        assertTrue(error(401) is DispatcharrError.KeyRefused)
        assertTrue(error(403) is DispatcharrError.NotAllowed)
        assertTrue(error(502) is DispatcharrError.Unreachable)
        assertTrue(error(200, "<html>secret") is DispatcharrError.NotDispatcharr)
        assertNull(error(200, "<html>secret").message)
        assertNotNull(assertThrows(DispatcharrError.NoStream::class.java) { runBlocking { MockWebServer().use { s -> s.enqueue(words("[]")); s.start(); Dispatcharr(DispatcharrLink(s.url("/").toString(), "k"), OkHttpClient()).channel(1, "X", null, true) } } })
    }
    private fun serveOne(code: Int, body: String): Throwable = MockWebServer().use { s ->
        s.enqueue(MockResponse.Builder().code(code).body(body).build()); s.start()
        assertThrows(DispatcharrError::class.java) { runBlocking { Dispatcharr(DispatcharrLink(s.url("/").toString(), "k"), OkHttpClient()).recordings(0) } }
    }
}
