// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.await
import com.ari1008.tribune.live.LiveTv
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/** An HLS playlist, as far as recording needs it. */
sealed interface HlsList {
    class Segment(val sequence: Long, val url: HttpUrl)
    class Media(val seconds: Double, val start: HttpUrl?, val segments: List<Segment>, val isEncrypted: Boolean, val hasEnded: Boolean) : HlsList
    /** The same channel at several qualities, best first. */
    class Master(val streams: List<HttpUrl>) : HlsList

    companion object {
        fun read(text: String, base: HttpUrl): HlsList? {
            val lines = text.lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.toList()
            if (lines.firstOrNull()?.removePrefix("\uFEFF")?.startsWith("#EXTM3U") != true) return null
            return if (lines.any { it.startsWith("#EXT-X-STREAM-INF") }) master(lines, base) else media(lines, base)
        }

        private fun master(lines: List<String>, base: HttpUrl): Master {
            val streams = ArrayList<Pair<HttpUrl, Long>>()
            var speed: Long? = null
            for (line in lines) {
                if (line.startsWith("#EXT-X-STREAM-INF:")) speed = attribute(line, "BANDWIDTH")?.toLongOrNull() ?: 0
                else if (!line.startsWith("#") && speed != null) { base.resolve(line)?.let { streams += it to speed!! }; speed = null }
            }
            return Master(streams.sortedByDescending { it.second }.map { it.first })
        }

        private fun media(lines: List<String>, base: HttpUrl): Media {
            var sequence = 0L; var seconds = 6.0; var start: HttpUrl? = null; var isEncrypted = false; var hasEnded = false
            val segments = ArrayList<Segment>()
            for (line in lines) when {
                line.startsWith("#EXT-X-MEDIA-SEQUENCE:") -> sequence = line.substringAfter(':').toLongOrNull() ?: 0
                line.startsWith("#EXT-X-TARGETDURATION:") -> seconds = line.substringAfter(':').toDoubleOrNull() ?: seconds
                line.startsWith("#EXT-X-MAP:") -> start = attribute(line, "URI")?.let(base::resolve)
                line.startsWith("#EXT-X-KEY:") -> isEncrypted = attribute(line, "METHOD") != "NONE"
                line.startsWith("#EXT-X-ENDLIST") -> hasEnded = true
                !line.startsWith("#") -> base.resolve(line)?.let { segments += Segment(sequence++, it) }
            }
            return Media(seconds, start, segments, isEncrypted, hasEnded)
        }

        private fun attribute(line: String, name: String): String? =
            Regex("[:,]$name=(\"[^\"]*\"|[^,]*)").find(line)?.groupValues?.get(1)?.trim('"')
    }
}

/** Why a recording ends before its time. Never holds an address. */
class CaptureStopped(val trouble: RecordingTrouble) : Exception()

/** Writes a live channel to a file until its time is up, and joins it again each time the connection drops. */
class LiveCapture(
    private val http: OkHttpClient, private val headers: Map<String, String>,
    private val now: () -> Long = System::currentTimeMillis, private val waits: List<Long> = listOf(1_000, 2_000, 5_000, 10_000, 20_000, 30_000, 60_000, 60_000, 60_000, 60_000),
) {
    /** [until] is asked again and again: another plan, or the viewer, can shorten it. */
    suspend fun record(address: String, file: File, until: () -> Long, progress: (Long) -> Unit) = withContext(Dispatchers.IO) {
        val url = address.toHttpUrlOrNull() ?: throw CaptureStopped(RecordingTrouble.NO_CHANNEL)
        val out = Output(file, progress)
        out.use {
            var failures = 0
            while (now() < until()) {
                val before = out.bytes
                var trouble = RecordingTrouble.NO_ANSWER
                try { connect(url, out, until) } catch (e: CancellationException) { throw e } catch (e: CaptureStopped) {
                    if (e.trouble != RecordingTrouble.REFUSED && e.trouble != RecordingTrouble.NO_ANSWER) throw e
                    trouble = e.trouble
                } catch (_: ServerError) { } catch (_: IOException) { }
                currentCoroutineContext().ensureActive()
                // A connection that brought something starts the waits over. Once something is recorded, it is worth trying to the end.
                failures = if (out.bytes > before) 0 else failures + 1
                if (out.bytes == 0L && failures > waits.size) throw CaptureStopped(trouble)
                val wait = waits[failures.coerceAtMost(waits.lastIndex)]
                if (now() < until()) delay(wait.coerceAtMost((until() - now()).coerceAtLeast(1)))
            }
        }
    }

    /** Copies an archive, which ends by itself. Told apart from a drop when the provider says its length, or lists its pieces. */
    suspend fun copyWhole(address: String, file: File, progress: (Long) -> Unit) = withContext(Dispatchers.IO) {
        val url = address.toHttpUrlOrNull() ?: throw CaptureStopped(RecordingTrouble.NO_CHANNEL)
        Output(file, progress).use { out ->
            connect(url, out, { Long.MAX_VALUE }, whole = true)
            if (out.bytes == 0L) throw CaptureStopped(RecordingTrouble.NO_ANSWER)
        }
    }

    private suspend fun connect(url: HttpUrl, out: Output, until: () -> Long, whole: Boolean = false) {
        val list = open(url) { answer ->
            val stream = answer.body.byteStream()
            val piece = ByteArray(1 shl 16)
            var first = true
            while (now() < until()) {
                val read = stream.read(piece)
                if (read < 0) break
                currentCoroutineContext().ensureActive()
                if (first && String(piece, 0, minOf(read, 10), Charsets.UTF_8).removePrefix("\uFEFF").startsWith("#EXTM3U")) return@open true
                if (first && looksLikePage(piece, read)) throw CaptureStopped(RecordingTrouble.REFUSED)
                first = false
                out.write(piece, read)
            }
            false
        }
        if (list) follow(url, out, until, 0, whole)
    }

    /** Some panels answer 200 with a page of words when the line is taken. */
    private fun looksLikePage(piece: ByteArray, read: Int) = read > 0 && (piece[0] == '<'.code.toByte() || piece[0] == '{'.code.toByte())

    private suspend fun follow(url: HttpUrl, out: Output, until: () -> Long, depth: Int, whole: Boolean) {
        var last: Long? = null
        var hasStart = false
        while (now() < until()) {
            val (text, base) = open(url) { it.body.string() to it.request.url }
            when (val list = HlsList.read(text, base)) {
                null -> throw CaptureStopped(RecordingTrouble.REFUSED)
                is HlsList.Master -> return follow(list.streams.firstOrNull()?.takeIf { depth == 0 } ?: throw CaptureStopped(RecordingTrouble.REFUSED), out, until, depth + 1, whole)
                is HlsList.Media -> {
                    if (list.isEncrypted) throw CaptureStopped(RecordingTrouble.ENCRYPTED)
                    if (!hasStart && list.start != null) { copy(list.start, out); hasStart = true }
                    val seen = last?.takeIf { (list.segments.lastOrNull()?.sequence ?: it) >= it }
                    // A playlist also lists the last minutes: join near its end, where live is.
                    val fresh = if (seen == null) (if (whole) list.segments else list.segments.takeLast(3)) else list.segments.filter { it.sequence > seen }
                    for (segment in fresh) { copy(segment.url, out); last = segment.sequence; if (now() >= until()) return }
                    if (list.hasEnded || whole) return
                    delay((list.seconds * 500).toLong().coerceIn(500, 10_000))
                }
            }
        }
    }

    /** One segment at a time in the file: half of one would stay there if the connection dropped, and come again whole. */
    private suspend fun copy(url: HttpUrl, out: Output) { val bytes = open(url) { it.body.bytes() }; out.write(bytes, bytes.size) }

    private suspend fun <T> open(url: HttpUrl, read: suspend (Response) -> T): T = coroutineScope {
        val request = Request.Builder().url(url).header("User-Agent", LiveTv.USER_AGENT)
        headers.forEach { (name, value) -> request.header(name, value) }
        val call = http.newCall(request.build())
        // Reading blocks its thread: stopping has to close the connection.
        val guard = launch(Dispatchers.Default) { try { awaitCancellation() } finally { call.cancel() } }
        try {
            call.await().use { answer ->
                if (!answer.isSuccessful) throw CaptureStopped(RecordingTrouble.REFUSED)
                read(answer)
            }
        } finally { guard.cancel() }
    }

    private class Output(private val file: File, private val progress: (Long) -> Unit) : AutoCloseable {
        private val stream = FileOutputStream(file)
        var bytes = 0L; private set
        private var told = 0L
        fun write(piece: ByteArray, count: Int) {
            try { stream.write(piece, 0, count) } catch (_: IOException) { throw CaptureStopped(RecordingTrouble.NO_SPACE) }
            bytes += count
            if (bytes - told < STEP && told > 0) return
            told = bytes
            progress(bytes)
            if (file.parentFile.let { it != null && it.usableSpace in 1 until RecordingRules.MARGIN / 2 }) throw CaptureStopped(RecordingTrouble.NO_SPACE)
        }
        override fun close() { runCatching { stream.close() }; progress(bytes) }
    }

    private companion object { const val STEP = 1_000_000L }
}
