// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.cast.CastDevice
import com.ari1008.tribune.cast.CastError
import com.ari1008.tribune.cast.CastMedia
import com.ari1008.tribune.cast.CastMessage
import com.ari1008.tribune.cast.CastPlaylist
import com.ari1008.tribune.cast.CastReceiver
import com.ari1008.tribune.cast.CastRelay
import com.ari1008.tribune.cast.CastStatus
import com.ari1008.tribune.cast.TsSegmenter
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.DataInputStream
import java.net.InetAddress

class CastTest {
    // The protocol

    @Test fun aMessageComesBackAsItWasSent() {
        val sent = CastMessage("sender-0", "receiver-0", CastMessage.MEDIA, "é".repeat(200))
        val wire = DataInputStream((sent.framed() + sent.copy(payload = "{}").framed()).inputStream())
        assertEquals(sent, CastMessage.read(wire))
        assertEquals("{}", CastMessage.read(wire).payload)
    }

    @Test fun aMessageCutShortIsNotRead() {
        val body = CastMessage("a", "b", "c", "d").framed().drop(4).toByteArray()
        assertEquals("d", CastMessage.parse(body)?.payload)
        assertNull(CastMessage.parse(body.copyOf(body.size - 1)))
        assertNull(CastMessage.parse(byteArrayOf(0x12, -1, -1, -1, -1, -1, -1, -1, -1, 0x7F)))
    }

    private fun json(text: String) = Json.parseToJsonElement(text).jsonObject

    @Test fun theClockRunsOnBetweenTwoReports() {
        val playing = CastStatus.of(json("""{"mediaSessionId":1,"playerState":"PLAYING","currentTime":10,"playbackRate":1,"media":{"duration":20.5}}"""), null, 1_000)!!
        assertEquals(12_000, playing.position(3_000))
        assertEquals(20_500, playing.position(60_000))
        val paused = CastStatus.of(json("""{"mediaSessionId":1,"playerState":"PAUSED"}"""), playing, 3_000)!!
        assertEquals(12_000, paused.position(9_000))
        assertEquals(20_500L, paused.durationMs)
        assertNull(CastStatus.of(json("""{"mediaSessionId":2,"playerState":"PLAYING"}"""), playing, 0)!!.durationMs)
    }

    @Test fun theReceiverTellsItsPlayerAndItsVolume() {
        val status = CastReceiver.of(json("""{"status":{"applications":[{"appId":"CC1AD845","sessionId":"s","transportId":"t"}],"volume":{"level":0.5,"muted":true,"controlType":"fixed"}}}"""))
        assertEquals("t", status.app?.transport)
        assertFalse(status.volume!!.canChange)
        assertNull(CastReceiver.of(json("""{"status":{}}""")).app)
    }

    @Test fun aChannelHasNoPlaceToStartFrom() {
        val film = CastMedia("http://a", "Film", null, null, isLive = false, startMs = 1_500, durationMs = 60_000).request().toString()
        assertTrue("\"currentTime\":1.5" in film && "\"duration\":60.0" in film && "BUFFERED" in film)
        val channel = CastMedia("http://a", "Une", null, null, isLive = true, startMs = 1_500).request().toString()
        assertTrue("currentTime" !in channel && "LIVE" in channel)
    }

    @Test fun aSpeakerIsNotOffered() {
        val host = InetAddress.getLoopbackAddress()
        assertEquals("Salon", CastDevice.of("x", mapOf("fn" to "Salon", "ca" to "4101"), host, 8009)?.name)
        assertNull(CastDevice.of("x", mapOf("fn" to "Enceinte", "ca" to "2052"), host, 8009))
    }

    // The channel, cut in pieces

    /** A stream of its own making: tables, then a frame every 40 ms, a key frame each second. */
    private fun stream(seconds: Int, from: Double = 100.0, type: Int = 0x1B): ByteArray {
        val out = Buffer()
        fun packet(pid: Int, starts: Boolean, payload: ByteArray, key: Boolean = false) {
            val b = ByteArray(188) { -1 }
            b[0] = 0x47; b[1] = ((if (starts) 0x40 else 0) or (pid shr 8)).toByte(); b[2] = pid.toByte()
            val fill = 184 - payload.size
            b[3] = (if (fill > 0) 0x30 else 0x10).toByte()
            if (fill > 0) { b[4] = (fill - 1).toByte(); if (fill > 1) b[5] = if (key) 0x40 else 0 }
            payload.copyInto(b, 188 - payload.size)
            out.write(b)
        }
        fun bytes(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }
        for (frame in 0 until seconds * 25) {
            if (frame % 25 == 0) {
                packet(0, true, bytes(0, 0, 0xB0, 13, 0, 1, 0xC1, 0, 0, 0, 1, 0xE1, 0, 0, 0, 0, 0))
                packet(0x100, true, bytes(0, 2, 0xB0, 23, 0, 1, 0xC1, 0, 0, 0xE1, 1, 0xF0, 0, 0x0F, 0xE1, 2, 0xF0, 0, type, 0xE1, 1, 0xF0, 0, 0, 0, 0, 0))
            }
            val t = ((from + frame / 25.0) * 90_000).toLong()
            packet(0x101, true, bytes(0, 0, 1, 0xE0, 0, 0, 0x80, 0x80, 5, (0x21 or ((t shr 29).toInt() and 0x0E)), (t shr 22).toInt(), ((t shr 14).toInt() or 1), (t shr 7).toInt(), ((t shl 1).toInt() or 1), 9, 9, 9), key = frame % 25 == 0)
        }
        return out.readByteArray()
    }

    @Test fun aChannelIsCutAtItsKeyFrames() {
        val cutter = TsSegmenter()
        val bytes = stream(13)
        // As it comes from a network: in parts that fall anywhere.
        val done = bytes.toList().chunked(1_000).flatMap { cutter.append(it.toByteArray()) }
        assertEquals(listOf(4.0, 4.0, 4.0), done.map { Math.round(it.seconds * 100) / 100.0 })
        assertEquals(listOf(0, 1, 2), done.map { it.number })
        // Each opens with the tables that say what is in it.
        for (segment in done) { assertEquals(0, segment.data[2].toInt()); assertEquals(1, segment.data[188 + 1].toInt() and 0x1F); assertEquals(0, segment.data.size % 188) }
        assertFalse(cutter.isUnsupported)
    }

    @Test fun aStreamJoinedAgainIsMarked() {
        val cutter = TsSegmenter()
        val before = cutter.append(stream(9))
        cutter.restart()
        val after = cutter.append(stream(9, from = 5.0))
        assertEquals(listOf(false, false, true, false), (before + after).map { it.isBreak })
        assertTrue("#EXT-X-DISCONTINUITY\n#EXTINF:4.000,\nsegment-2.ts" in CastPlaylist.live(before + after))
    }

    @Test fun hevcIsRefused() { val cutter = TsSegmenter(); cutter.append(stream(2, type = 0x24)); assertTrue(cutter.isUnsupported) }

    @Test fun thePlaylistTellsTheLastSegmentsAlone() {
        val all = List(9) { TsSegmenter.Segment(it, 4.04, ByteArray(0), false) }
        val text = CastPlaylist.live(all)
        assertTrue("MEDIA-SEQUENCE:3" in text && "TARGETDURATION:5" in text && "segment-2.ts" !in text)
    }

    @Test fun everyAddressOfAPlaylistPassesHere() {
        val text = CastPlaylist.rewritten("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k.key\",IV=1\n#EXTINF:4,\n/a/1.ts?x=1\n", "http://p.tv/live/i.m3u8".toHttpUrl()) { "<$it>" }
        assertEquals("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"<http://p.tv/live/k.key>\",IV=1\n#EXTINF:4,\n<http://p.tv/a/1.ts?x=1>\n", text)
        val url = "http://p.tv/a/1.ts?x=é&y=1+2".toHttpUrl()
        assertEquals(url, CastRelay.address(CastRelay.name(url)))
        assertNull(CastRelay.address("relay-" + "ZmlsZTovLy9ldGMvaG9zdHM"))
    }

    // Through this device

    private fun panel(answer: (RecordedRequest) -> MockResponse) = MockWebServer().apply {
        dispatcher = object : Dispatcher() { override fun dispatch(request: RecordedRequest) = answer(request) }
        start()
    }
    private val http = OkHttpClient()
    private fun get(url: String) = http.newCall(Request.Builder().url(url).build()).execute().use { Triple(it.code, it.headers, it.body.bytes()) }

    @Test fun theTvReadsAChannelThroughThisDevice() = panel { MockResponse.Builder().body(Buffer().write(stream(13))).build() }.use { panel ->
        runBlocking {
            val relay = CastRelay(panel.url("/live/u/secret/1.ts").toString(), mapOf("User-Agent" to "Test"), http)
            val address = relay.start("127.0.0.1")
            assertFalse("secret" in address)
            val (code, headers, list) = get(address)
            assertEquals(200, code); assertEquals("*", headers["Access-Control-Allow-Origin"])
            assertTrue("segment-0.ts" in list.decodeToString())
            assertTrue(get(address.replace("index.m3u8", "segment-1.ts")).third.size > 188)
            assertEquals("Test", panel.takeRequest().headers["User-Agent"])
            // Nobody else on the network reads it.
            assertEquals(404, get("http://127.0.0.1:${address.toHttpUrl().port}/index.m3u8").first)
            assertEquals(404, get("http://127.0.0.1:${address.toHttpUrl().port}/other/index.m3u8").first)
            relay.stop()
            try { get(address); fail("still open") } catch (_: java.io.IOException) { }
        }
    }

    @Test fun aProvidersOwnPlaylistIsPassedOn() = panel { request ->
        if (request.url.encodedPath.endsWith(".ts")) MockResponse(200, body = "piece") else MockResponse(200, body = "#EXTM3U\n#EXTINF:4,\n/seg/1.ts\n")
    }.use { panel ->
        runBlocking {
            val relay = CastRelay(panel.url("/list.m3u8").toString(), emptyMap(), http)
            val address = relay.start("127.0.0.1")
            val piece = get(address).third.decodeToString().lines()[2]
            assertTrue(piece.startsWith("relay-"))
            assertEquals("piece", get(address.replace("index.m3u8", piece)).third.decodeToString())
            relay.stop()
        }
    }

    @Test fun aChannelInHevcSaysSo() = panel { MockResponse.Builder().body(Buffer().write(stream(13, type = 0x24))).build() }.use { panel ->
        runBlocking {
            val relay = CastRelay(panel.url("/1.ts").toString(), emptyMap(), http)
            try { relay.start("127.0.0.1"); fail("played") } catch (_: CastError.UnsupportedVideo) { } finally { relay.stop() }
        }
    }
}
