// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import java.io.BufferedReader
import java.io.InputStream
import java.net.URLDecoder

/** Reads an M3U list line by line, so that a large one never sits whole in memory. */
object Playlist {
    class Result(val channels: List<Channel>, val guide: String?)

    fun read(input: InputStream): Result {
        val lines = input.bufferedReader()
        val first = firstLine(lines)?.trimStart('\uFEFF')?.trim() ?: throw LiveError.NotAList()
        if (!first.startsWith("#EXTM3U", ignoreCase = true)) throw LiveError.NotAList()
        val channels = ArrayList<Channel>()
        val seen = HashSet<String>()
        var info: String? = null
        var group: String? = null
        for (raw in lines.lineSequence()) {
            val line = raw.trim()
            when {
                line.isEmpty() -> Unit
                line.startsWith("#EXTINF:", ignoreCase = true) -> info = line
                line.startsWith("#EXTGRP:", ignoreCase = true) -> group = line.substring(8).trim()
                line.startsWith("#") -> Unit
                else -> {
                    info?.let { channel(it, line, group) }?.let { made ->
                        // Two entries with one id are two channels.
                        var id = made.id; var n = 2
                        while (!seen.add(id)) id = "${made.id}#${n++}"
                        channels += if (id == made.id) made else made.numbered(id)
                    }
                    info = null; group = null
                }
            }
        }
        val guide = listOf("x-tvg-url", "url-tvg", "tvg-url").firstNotNullOfOrNull { attribute(first, it) }?.substringBefore(',')?.trim()
        return Result(channels, guide?.takeIf { it.startsWith("http://", true) || it.startsWith("https://", true) })
    }

    private fun firstLine(lines: BufferedReader): String? {
        while (true) { val line = lines.readLine() ?: return null; if (line.isNotBlank()) return line }
    }

    private fun channel(info: String, address: String, groupLine: String?): Channel? {
        val comma = nameStart(info).takeIf { it >= 0 } ?: info.lastIndexOf(',').takeIf { it >= 0 } ?: return null
        val attributes = info.substring(0, comma)
        val name = info.substring(comma + 1).trim().ifEmpty { return null }
        val (url, headers) = stream(address) ?: return null
        val guideId = attribute(attributes, "tvg-id")
        val group = attribute(attributes, "group-title") ?: groupLine?.ifEmpty { null }
        return Channel(
            "${guideId.orEmpty()}|$name|${group.orEmpty()}", name, attribute(attributes, "tvg-logo"), group,
            (attribute(attributes, "tvg-chno") ?: attribute(attributes, "channel-number"))?.toIntOrNull(),
            listOfNotNull(guideId, attribute(attributes, "tvg-name"), name).distinct(), url, headers,
            archive = ChannelArchive.of(attribute(attributes, "catchup") ?: attribute(attributes, "catchup-type"), attribute(attributes, "catchup-days") ?: attribute(attributes, "timeshift"), attribute(attributes, "catchup-source")),
        )
    }

    /** The first comma outside a quoted value. A quote opens one only right after `=`, so an apostrophe swallows nothing. */
    private fun nameStart(info: String): Int {
        var quote = ' '
        var previous = ' '
        info.forEachIndexed { i, c ->
            if (quote != ' ') { if (c == quote) quote = ' ' }
            else if (c == ',') return i
            else if ((c == '"' || c == '\'') && previous == '=') quote = c
            previous = c
        }
        return -1
    }

    private fun attribute(text: String, name: String): String? {
        var at = text.indexOf("$name=", ignoreCase = true)
        // "tvg-id=" is also the end of a longer name.
        while (at > 0 && !text[at - 1].isWhitespace()) at = text.indexOf("$name=", at + 1, ignoreCase = true)
        if (at < 0) return null
        val start = at + name.length + 1
        val quote = text.getOrNull(start) ?: return null
        val value = if (quote == '"' || quote == '\'') text.substring(start + 1).substringBefore(quote)
        else text.substring(start).takeWhile { !it.isWhitespace() && it != ',' }
        return value.trim().ifEmpty { null }
    }

    /** `url|User-Agent=…&Referer=…`, as Kodi writes it. Only network streams: a list must not name a file of the device. */
    fun stream(line: String): Pair<String, Map<String, String>>? {
        val url = line.substringBefore('|').trim()
        if (listOf("http://", "https://").none { url.startsWith(it, ignoreCase = true) }) return null
        val headers = line.substringAfter('|', "").split('&').mapNotNull { pair ->
            val name = pair.substringBefore('=').trim()
            val value = runCatching { URLDecoder.decode(pair.substringAfter('=', "").trim().replace("+", "%2B"), "UTF-8") }.getOrNull()
            // A line break would add a header of its own.
            if (name.isEmpty() || value.isNullOrEmpty() || value.any { it < ' ' || it > '~' } || !name.all { it.isLetterOrDigit() && it < '\u007f' || it == '-' }) null else name to value
        }.toMap()
        return url to headers
    }
}
