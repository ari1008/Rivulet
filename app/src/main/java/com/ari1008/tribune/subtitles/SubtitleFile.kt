// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.subtitles

import com.ari1008.tribune.data.await
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import java.util.zip.ZipInputStream

/** A subtitle ready for the player, whatever it came in. Its text is always UTF-8. */
class SubtitleFile(val name: String, val format: Format, val text: String) {
    enum class Format { SRT, ASS, VTT }
    class Raw(val name: String, val bytes: ByteArray)

    companion object {
        /** Far more than any subtitle, and too little for a zip bomb to matter. */
        const val MAX_BYTES = 32 * 1024 * 1024
        private const val MAX_ENTRIES = 200
        private val EXTENSIONS = setOf("srt", "ass", "ssa", "vtt", "txt", "sub")
        private val SRT_TIME = Regex("\\d{1,2}:\\d{2}:\\d{2}[,.]\\d{1,3}\\s*-->\\s*\\d{1,2}:\\d{2}:\\d{2}")

        /** [files] is one download, or what the person picked at once. [language] is the one the service announced. */
        fun read(files: List<Raw>, language: String?, query: SubtitleQuery?): SubtitleFile {
            val opened = files.flatMap { if (isZip(it.bytes)) unzipped(it.bytes) else listOf(it) }
            return best(opened.mapNotNull { recognized(it, language ?: Languages.inFileName(it.name)) }, query) ?: throw SubtitleError.Unreadable()
        }

        /** A pack holds a whole season, or one subtitle in several versions. */
        private fun best(files: List<SubtitleFile>, query: SubtitleQuery?): SubtitleFile? {
            if (query == null) return files.firstOrNull()
            var named = files.map { it to ReleaseName(it.name) }
            val episode = query.title.episode?.let { ReleaseName.Episode(it.season, it.number) }
            if (episode != null && named.any { it.second.episodes.isNotEmpty() }) named = named.filter { episode in it.second.episodes }
            val playing = query.title.fileName?.let(::ReleaseName)
            return named.maxByOrNull { SubtitleRanking.fit(it.second, playing).first }?.first
        }

        private fun isZip(bytes: ByteArray) = bytes.size > 4 && bytes[0] == 0x50.toByte() && bytes[1] == 0x4B.toByte() && bytes[2] == 3.toByte() && bytes[3] == 4.toByte()

        private fun unzipped(bytes: ByteArray): List<Raw> {
            val found = ArrayList<Raw>()
            var room = MAX_BYTES
            runCatching {
                ZipInputStream(ByteArrayInputStream(bytes), Charsets.ISO_8859_1).use { zip ->
                    repeat(MAX_ENTRIES) {
                        val entry = zip.nextEntry ?: return@runCatching
                        val name = entry.name.substringAfterLast('/')
                        // macOS adds a "__MACOSX/._name" twin to each file.
                        if (entry.isDirectory || name.startsWith(".") || name.substringAfterLast('.').lowercase() !in EXTENSIONS) return@repeat
                        // The size a zip announces can lie: what comes out is what counts.
                        val out = ByteArrayOutputStream()
                        val part = ByteArray(16 * 1024)
                        while (true) {
                            val n = zip.read(part)
                            if (n < 0) break
                            room -= n
                            if (room < 0) return@runCatching
                            out.write(part, 0, n)
                        }
                        found += Raw(name, out.toByteArray())
                    }
                }
            }
            return found
        }

        /** By content, not by name: a service can answer with a web page, and a `.txt` can be a subtitle. */
        private fun recognized(file: Raw, language: String?): SubtitleFile? {
            val text = decode(file.bytes, language).trimStart('\uFEFF')
            val start = text.take(4000).trimStart()
            val format = when {
                start.startsWith("WEBVTT") -> Format.VTT
                "[Script Info]" in start || "[Events]" in text -> Format.ASS
                SRT_TIME.containsMatchIn(text) -> Format.SRT
                else -> return null
            }
            return SubtitleFile(file.name, format, text)
        }

        /** [language] says which old encoding a file that is not Unicode was written in. */
        fun decode(bytes: ByteArray, language: String?): String {
            if (bytes.size >= 2) {
                val mark = (bytes[0].toInt() and 0xFF shl 8) or (bytes[1].toInt() and 0xFF)
                if (mark == 0xFFFE || mark == 0xFEFF) return String(bytes, Charsets.UTF_16)
            }
            for (name in listOf("UTF-8") + encodings(language)) {
                val strict = runCatching { Charset.forName(name) }.getOrNull()?.newDecoder()?.onMalformedInput(CodingErrorAction.REPORT)?.onUnmappableCharacter(CodingErrorAction.REPORT) ?: continue
                runCatching { strict.decode(ByteBuffer.wrap(bytes)).toString() }.getOrNull()?.let { return it }
            }
            return String(bytes, Charsets.ISO_8859_1)
        }

        /** The encodings a language's old files use, the likeliest first. */
        private fun encodings(language: String?): List<String> = when (language) {
            "pl", "cs", "sk", "hu", "ro", "hr", "sl", "bs" -> listOf("windows-1250")
            "ru", "uk", "bg", "sr", "mk", "be" -> listOf("windows-1251")
            "el" -> listOf("windows-1253")
            "tr" -> listOf("windows-1254")
            "he" -> listOf("windows-1255")
            "ar", "fa" -> listOf("windows-1256")
            "vi" -> listOf("windows-1258")
            "th" -> listOf("windows-874", "TIS-620")
            "ja" -> listOf("Shift_JIS", "EUC-JP")
            "ko" -> listOf("EUC-KR")
            "zh" -> listOf("GB18030", "Big5")
            else -> listOf("windows-1252")
        }
    }
}

/** OpenSubtitles' fingerprint: the size, and the sum of the first and last 64 KB. */
object MovieHash {
    const val CHUNK = 65_536

    fun of(size: Long, head: ByteArray, tail: ByteArray): String? {
        if (size < CHUNK * 2L || head.size != CHUNK || tail.size != CHUNK) return null
        var sum = size
        for (part in listOf(head, tail)) {
            val words = ByteBuffer.wrap(part).order(java.nio.ByteOrder.LITTLE_ENDIAN).asLongBuffer()
            while (words.hasRemaining()) sum += words.get()
        }
        return java.lang.Long.toHexString(sum).padStart(16, '0')
    }

    fun of(file: java.io.File): String? = runCatching {
        java.io.RandomAccessFile(file, "r").use { f ->
            if (f.length() < CHUNK * 2L) return null
            val head = ByteArray(CHUNK).also(f::readFully)
            f.seek(f.length() - CHUNK)
            of(f.length(), head, ByteArray(CHUNK).also(f::readFully))
        }
    }.getOrNull()
}

/** Reads the two ends of a file on a server, and nothing more. */
suspend fun MovieHash.of(http: OkHttpClient, file: () -> Request.Builder): String? = withContext(Dispatchers.IO) {
    fun part(from: Long, answer: Response): Pair<ByteArray, Long>? {
        // A server that ignores the range would send the whole film.
        if (answer.code != 206) return null
        val size = answer.header("Content-Range")?.substringAfterLast('/')?.toLongOrNull() ?: return null
        if (size - from < MovieHash.CHUNK) return null
        return answer.body.source().readByteArray(MovieHash.CHUNK.toLong()) to size
    }
    suspend fun read(from: Long) = http.newCall(file().header("Range", "bytes=$from-${from + MovieHash.CHUNK - 1}").build()).await().use { part(from, it) }
    val (head, size) = read(0) ?: return@withContext null
    val (tail, _) = read((size - MovieHash.CHUNK).coerceAtLeast(0)) ?: return@withContext null
    of(size, head, tail)
}
