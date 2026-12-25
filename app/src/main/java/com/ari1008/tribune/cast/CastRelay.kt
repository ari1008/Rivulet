// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.await
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import okhttp3.Call
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8
import java.io.IOException
import java.net.ServerSocket
import java.net.Socket
import java.util.Locale
import java.util.UUID
import kotlin.math.ceil

/** The playlists the relay hands to the TV. */
object CastPlaylist {
    /** What the TV is told about; a few older ones stay for a TV that is a little late. */
    private const val LISTED = 6

    fun live(segments: List<TsSegmenter.Segment>): String = buildString {
        val shown = segments.takeLast(LISTED)
        append("#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:${ceil(shown.maxOfOrNull { it.seconds } ?: 4.0).toInt()}\n#EXT-X-MEDIA-SEQUENCE:${shown.firstOrNull()?.number ?: 0}\n")
        for (segment in shown) {
            if (segment.isBreak) append("#EXT-X-DISCONTINUITY\n")
            append(String.format(Locale.ROOT, "#EXTINF:%.3f,\nsegment-%d.ts\n", segment.seconds, segment.number))
        }
    }

    /** A provider's playlist with every address in it, on its own line or in a tag's `URI`, passed through [relay]. */
    fun rewritten(text: String, from: HttpUrl, relay: (HttpUrl) -> String): String {
        fun relayed(address: String) = from.resolve(address)?.let(relay) ?: address
        return text.lineSequence().joinToString("\n") { raw ->
            val line = raw.trim()
            if (!line.startsWith("#")) return@joinToString if (line.isEmpty()) line else relayed(line)
            val start = line.indexOf("URI=\"").takeIf { it >= 0 }?.plus(5) ?: return@joinToString line
            val end = line.indexOf('"', start).takeIf { it >= 0 } ?: return@joinToString line
            line.take(start) + relayed(line.substring(start, end)) + line.substring(end)
        }
    }
}

/**
 * Hands a stream to the TV through this device. A provider's channel has no playlist, or lacks the permission the TV's
 * player asks for, and may want headers the TV can't send; this device adds all three. It has to stay awake for as long
 * as the channel plays.
 */
class CastRelay(private val source: String, private val headers: Map<String, String>, private val http: OkHttpClient) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    /** In every address, so that nothing else on the network can read the channel. */
    private val secret = UUID.randomUUID().toString()
    private val server = ServerSocket(0)
    private val segmenter = TsSegmenter()
    @Volatile private var segments = emptyList<TsSegmenter.Segment>()
    /** The provider sends a playlist of its own, found here after redirections. */
    @Volatile private var playlist: HttpUrl? = null
    @Volatile private var reading: Call? = null
    @Volatile private var failure: CastError? = null

    /** Opens the stream and returns the address to give the TV, once there is something to play. [address] is this device's, as the TV sees it. */
    suspend fun start(address: String): String {
        scope.launch { serve() }
        scope.launch { read() }
        val limit = System.nanoTime() + START_NS
        while (playlist == null && segments.size < 2) {
            failure?.let { throw it }
            if (System.nanoTime() > limit) throw CastError.CannotPlay()
            delay(200)
        }
        return "http://$address:${server.localPort}/$secret/index.m3u8"
    }

    fun stop() {
        scope.cancel()
        // A stalled read would keep the subscription's stream for half a minute.
        reading?.cancel()
        runCatching { server.close() }
    }

    // From the provider

    /** Follows the channel, opening it again when it drops. */
    private suspend fun read() {
        var tries = 0
        while (tries < TRIES) {
            val before = segments.lastOrNull()?.number
            try { if (readOnce()) return } catch (e: CastError) { failure = e; return } catch (_: IOException) { } catch (_: ServerError) { }
            currentCoroutineContext().ensureActive()
            tries = if (segments.lastOrNull()?.number == before) tries + 1 else 0
            segmenter.restart()
            delay(2_000)
        }
        failure = CastError.CannotPlay()
    }

    /** True when the provider answered with a playlist, which is then fetched each time the TV asks. */
    private suspend fun readOnce(): Boolean {
        fetch(source.toHttpUrl()) { reading = it }.use { answer ->
            if (!answer.isSuccessful) throw IOException()
            val input = answer.body.source()
            if (input.request(MARK.size.toLong()) && input.rangeEquals(0, MARK)) { playlist = answer.request.url; return true }
            val chunk = ByteArray(TsSegmenter.PACKET * 174)
            while (true) {
                currentCoroutineContext().ensureActive()
                val n = input.read(chunk)
                if (n < 0) return false
                val new = segmenter.append(chunk, n)
                if (segmenter.isUnsupported) throw CastError.UnsupportedVideo()
                if (new.isNotEmpty()) segments = (segments + new).takeLast(KEPT)
            }
        }
    }

    private suspend fun fetch(url: HttpUrl, asked: (Call) -> Unit = {}): Response =
        http.newCall(Request.Builder().url(url).apply { headers.forEach { (name, value) -> header(name, value) } }.build()).also(asked).await()

    // To the TV

    private fun serve() {
        while (!server.isClosed) {
            val visitor = try { server.accept() } catch (_: IOException) { return }
            scope.launch { visitor.use { try { answer(it) } catch (_: IOException) { } } }
        }
    }

    private class Reply(val status: String, val type: String = "text/plain", val body: ByteArray = ByteArray(0))

    private suspend fun answer(visitor: Socket) {
        visitor.soTimeout = 10_000
        val head = visitor.inputStream.bufferedReader(Charsets.ISO_8859_1)
        val request = head.readLine()?.split(' ')?.takeIf { it.size >= 2 } ?: return
        // Read to its end: a connection closed with something unread is cut before the TV has the answer.
        var lines = 0
        while (lines++ < 100) if (head.readLine().isNullOrEmpty()) break
        // The TV's player is a web page: it asks for permission before fetching from another address.
        val reply = if (request[0] == "OPTIONS") Reply("204 No Content") else reply(request[1].substringBefore('?'))
        val top = listOf(
            "HTTP/1.1 ${reply.status}", "Content-Type: ${reply.type}", "Content-Length: ${reply.body.size}",
            "Access-Control-Allow-Origin: *", "Access-Control-Allow-Headers: *", "Access-Control-Allow-Private-Network: true",
            "Cache-Control: no-store", "Connection: close",
        ).joinToString("\r\n", postfix = "\r\n\r\n")
        val out = visitor.outputStream
        out.write(top.encodeToByteArray())
        if (request[0] != "HEAD") out.write(reply.body)
        out.flush()
    }

    private suspend fun reply(path: String): Reply {
        val parts = path.trim('/').split('/')
        if (parts.size != 2 || parts[0] != secret) return NOT_FOUND
        val name = parts[1]
        if (name == "index.m3u8") return playlist?.let { pass(it) } ?: Reply("200 OK", PLAYLIST, CastPlaylist.live(segments).encodeToByteArray())
        segments.firstOrNull { "segment-${it.number}.ts" == name }?.let { return Reply("200 OK", "video/mp2t", it.data) }
        return address(name)?.let { pass(it) } ?: NOT_FOUND
    }

    /** A file of the provider's own playlist, or a playlist inside it. */
    private suspend fun pass(url: HttpUrl): Reply = try {
        fetch(url).use { answer ->
            if (!answer.isSuccessful) return BAD_GATEWAY
            val body = answer.body.bytes()
            if (body.size < MARK.size || !MARK.rangeEquals(0, body, 0, MARK.size)) return Reply("200 OK", answer.header("Content-Type") ?: "video/mp2t", body)
            Reply("200 OK", PLAYLIST, CastPlaylist.rewritten(body.decodeToString(), answer.request.url, ::name).encodeToByteArray())
        }
    } catch (_: IOException) { BAD_GATEWAY } catch (_: ServerError) { BAD_GATEWAY }

    companion object {
        /** Segments kept for a TV that is a little late. */
        private const val KEPT = 10
        private const val TRIES = 5
        private const val START_NS = 25_000_000_000L
        private const val PLAYLIST = "application/vnd.apple.mpegurl"
        private val MARK = "#EXTM3U".encodeUtf8()
        private val NOT_FOUND = Reply("404 Not Found")
        private val BAD_GATEWAY = Reply("502 Bad Gateway")

        /** The provider's address as a file name here, and back. */
        fun name(url: HttpUrl): String = "relay-" + url.toString().encodeUtf8().base64Url().trimEnd('=')
        fun address(name: String): HttpUrl? = name.takeIf { it.startsWith("relay-") }?.removePrefix("relay-")?.decodeBase64()?.utf8()?.toHttpUrlOrNull()
    }
}
