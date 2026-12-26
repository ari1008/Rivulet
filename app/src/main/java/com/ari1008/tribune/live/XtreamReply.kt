// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.DecodeSequenceMode
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.decodeToSequence
import java.io.BufferedInputStream
import java.io.InputStream

/**
 * What an Xtream panel answers. Panels write 1 or "1" for the same field, so nothing is decoded into strict types.
 * No reply is ever put in an error: `player_api.php` repeats the password.
 */
@OptIn(ExperimentalSerializationApi::class)
object XtreamReply {
    private val json = Json { isLenient = true }

    internal fun JsonObject.text(name: String): String? = (this[name] as? JsonPrimitive)?.contentOrNull?.trim()?.ifEmpty { null }
    internal fun JsonObject.number(name: String): Long? = text(name)?.toDoubleOrNull()?.toLong()

    internal fun root(reply: String): JsonObject? = try { json.parseToJsonElement(reply.trimStart('\uFEFF')) as? JsonObject } catch (_: SerializationException) { null }

    /** Dead entries that only head a part of the list: "##### SPORT #####". */
    internal fun isHeading(name: String) = name.startsWith("###") || name.startsWith("===") || name.startsWith("***")

    /** The source with what the panel says of the account, or why it is refused. */
    fun account(source: LiveSource, reply: String, now: Long): LiveSource {
        val root = root(reply)
        val user = root?.get("user_info") as? JsonObject ?: throw LiveError.NotAList()
        if (user.number("auth") != 1L) throw LiveError.WrongLogin()
        when (user.text("status")?.lowercase()) {
            "banned", "disabled" -> throw LiveError.Blocked()
            "expired" -> throw LiveError.Expired()
        }
        // 0, "" and null all mean no end.
        val ends = user.number("exp_date")?.takeIf { it > 0 }?.times(1000)
        if (ends != null && ends < now) throw LiveError.Expired()
        val formats = (user["allowed_output_formats"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNull?.lowercase() }
        return source.copy(
            format = if (formats.isNotEmpty() && "ts" !in formats && "m3u8" in formats) "m3u8" else "ts",
            connections = user.number("max_connections")?.toInt()?.takeIf { it > 0 }, expiresAt = ends,
            zone = (root["server_info"] as? JsonObject)?.text("timezone"),
        )
    }

    /** How many streams of the account play now. */
    fun linesInUse(reply: String): Int? = (root(reply)?.get("user_info") as? JsonObject)?.number("active_cons")?.toInt()

    /** One entry at a time: the whole list can weigh 30 MB. An empty list may come as `{}`, `false` or `null`. */
    internal fun entries(input: InputStream): Sequence<JsonObject> {
        val text = BufferedInputStream(input, 1 shl 16)
        while (true) {
            text.mark(1)
            when (text.read()) {
                '['.code -> { text.reset(); return json.decodeToSequence<JsonElement>(text, DecodeSequenceMode.ARRAY_WRAPPED).filterIsInstance<JsonObject>() }
                '{'.code, 'f'.code, 'n'.code -> return emptySequence()
                ' '.code, '\n'.code, '\r'.code, '\t'.code, 0xEF, 0xBB, 0xBF -> Unit
                else -> throw LiveError.NotAList()
            }
        }
    }

    fun categories(input: InputStream): Map<String, String> = LinkedHashMap<String, String>().apply {
        for (entry in entries(input)) putIfAbsent(entry.text("category_id") ?: continue, entry.text("category_name") ?: continue)
    }

    /** In the order of the panel's folders, each kept in the panel's order. */
    fun channels(input: InputStream, categories: Map<String, String>): List<Channel> {
        val ranks = categories.keys.withIndex().associate { (i, id) -> id to i }
        val list = ArrayList<Pair<Int, Channel>>()
        try {
            for (entry in entries(input)) {
                if (entry.text("stream_type") == "radio_streams") continue
                val id = entry.text("stream_id") ?: continue
                val name = entry.text("name") ?: continue
                if (isHeading(name)) continue
                val folder = entry.text("category_id")
                list += (ranks[folder] ?: Int.MAX_VALUE) to Channel(
                    "xc$id", name, entry.text("stream_icon"), categories[folder], entry.number("num")?.toInt(), listOfNotNull(entry.text("epg_channel_id"), name),
                    isAdult = entry.number("is_adult") == 1L,
                    archive = if (entry.number("tv_archive") == 1L) ChannelArchive((entry.number("tv_archive_duration") ?: 1).toInt().coerceIn(1, 60)) else null,
                )
            }
        } catch (_: SerializationException) {
            if (list.isEmpty()) throw LiveError.NotAList()
        }
        return list.sortedBy { it.first }.map { it.second }
    }
}
