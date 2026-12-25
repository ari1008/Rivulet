// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.await
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.Programme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.time.Instant
import java.time.OffsetDateTime
import java.time.temporal.ChronoUnit
import java.util.concurrent.TimeUnit

/** The address of a Dispatcharr and its key, which stay in the encrypted store. */
@Serializable
data class DispatcharrLink(val address: String, val key: String) {
    companion object {
        /** What was typed: with or without `http://`, or a playlist link copied from Dispatcharr. */
        fun address(typed: String): String? {
            val url = typed.trim().let { if ("://" in it) it else "http://$it" }.toHttpUrlOrNull() ?: return null
            val path = url.encodedPath
            val end = listOf("/output/", "/api/").map { path.indexOf(it, ignoreCase = true) }.filter { it >= 0 }.minOrNull()
            return url.newBuilder().encodedPath((if (end != null) path.take(end) else path).trimEnd('/').ifEmpty { "/" }).query(null).fragment(null).build().toString()
        }
    }
}

sealed class DispatcharrError : Exception() {
    /** The computer is off or asleep, or this device is on another network. */
    class Unreachable : DispatcharrError()
    class WrongPassword : DispatcharrError()
    class KeyRefused : DispatcharrError()
    class NotAllowed : DispatcharrError()
    class NeedsAdministrator : DispatcharrError()
    /** Dispatcharr does not know this channel of the subscription. */
    class NoStream : DispatcharrError()
    class NotDispatcharr : DispatcharrError()
    class Http(val status: Int) : DispatcharrError()
}

/** A recording as Dispatcharr tells it. */
data class ServerRecording(
    val id: Int, val title: String, val subtitle: String?, val start: Long, val end: Long, val state: State,
    /** The channel of this app it was asked for, when it was asked from Tribune. */
    val channelId: String? = null, val serverChannel: Int = 0, val channelName: String? = null, val providerId: Int? = null,
    val bytes: Long? = null, val isCutShort: Boolean = false, val rule: SeriesRule? = null,
) {
    enum class State { TO_COME, RUNNING, /** Over, and its file is being put together. */ PREPARING, READY, FAILED }
    val isOver get() = state == State.PREPARING || state == State.READY || state == State.FAILED
    fun isOn(now: Long) = when (state) { State.RUNNING -> now < end + 600_000; State.TO_COME -> now in start until end; else -> false }
}

/** Every episode of a programme, or the new ones only. */
data class SeriesRule(val tvgId: String, val title: String?, val onlyNew: Boolean, val guide: Int?) {
    fun covers(tvgId: String?, title: String?, guide: Int?) =
        this.tvgId == tvgId.orEmpty() && (this.title.isNullOrEmpty() || this.title == title) && (this.guide == null || guide == null || this.guide == guide)
}

/** A channel of Dispatcharr's own, and the guide channel its series rules go by. */
class ServerChannel(val id: Int, val name: String?, val epg: Int?, val streams: List<Int>)
class GuideKey(val tvgId: String, val source: Int?)

/** Lenient on purpose: servers write the same field as a number or as text. */
internal fun JsonObject.text(name: String): String? = (this[name] as? JsonPrimitive)?.contentOrNull?.ifEmpty { null }
internal fun JsonObject.int(name: String): Int? = text(name)?.let { it.toIntOrNull() ?: it.toDoubleOrNull()?.toInt() }
internal fun JsonObject.inside(name: String): JsonObject? = this[name] as? JsonObject
internal fun JsonObject.flag(name: String): Boolean? = text(name)?.toBooleanStrictOrNull()

/** Dispatcharr's own words, for recording only: its playlist and its guide are never asked for. */
class Dispatcharr(private val link: DispatcharrLink, http: OkHttpClient) {
    private val http = http.newBuilder().callTimeout(12, TimeUnit.SECONDS).build()
    // Going through a whole guide takes it longer.
    private val slow = http.newBuilder().readTimeout(60, TimeUnit.SECONDS).build()
    private val base = link.address.toHttpUrlOrNull() ?: throw DispatcharrError.NotDispatcharr()

    // Recordings

    suspend fun recordings(now: Long): List<ServerRecording> {
        val all = list(ask("recordings/"))
        val rules = runCatching { rules() }.getOrDefault(emptyList())
        return all.mapNotNull { recording(it, rules, now) }.sortedBy { it.start }
    }

    /** What an account that may not record is told before it tries. */
    suspend fun check() { ask("recordings/", query = listOf("for_guide" to "true")) }

    suspend fun record(channel: Int, start: Long, end: Long, asked: String, programme: Programme?, tvgId: String?) {
        ask("recordings/", "POST", body = buildJsonObject {
            put("channel", "$channel"); put("start_time", time(start)); put("end_time", time(end))
            putJsonObject("custom_properties") {
                if (programme != null) putJsonObject("program") {
                    put("title", programme.title); put("start_time", time(programme.start)); put("end_time", time(programme.stop))
                    programme.subtitle?.let { put("sub_title", it) }
                    programme.about?.let { put("description", it) }
                    tvgId?.let { put("tvg_id", it) }
                }
                put("tribune_channel", asked)
            }
        })
    }

    suspend fun stop(id: Int) { ask("recordings/$id/stop/", "POST") }
    suspend fun delete(id: Int) { ask("recordings/$id/", "DELETE") }

    /** The file of a finished recording. The key goes in a header, never in the address. */
    fun file(id: Int): Request.Builder = Request.Builder().url(url("recordings/$id/file/")).header("X-API-Key", link.key)

    // Series

    suspend fun rules(): List<SeriesRule> = list(ask("series-rules/").let { (it as? JsonObject)?.get("rules") ?: it }).map {
        SeriesRule(it.text("tvg_id").orEmpty(), it.text("title"), it.text("mode") == "new", it.int("epg_source_id"))
    }
    /** Whether its guide holds this title: it may write it another way than the guide of this app. */
    suspend fun matches(guide: GuideKey, title: String, onlyNew: Boolean): Boolean =
        list((ask("series-rules/preview/", "POST", body = rule(guide, title, onlyNew) { put("limit", 1) }) as? JsonObject)?.get("matches")).isNotEmpty()
    suspend fun addRule(guide: GuideKey, title: String, onlyNew: Boolean, channel: Int) {
        ask("series-rules/", "POST", body = rule(guide, title, onlyNew) { put("channel_id", channel) })
        ask("series-rules/evaluate/", "POST", body = buildJsonObject { put("tvg_id", guide.tvgId) }, by = slow)
    }
    suspend fun delete(rule: SeriesRule) {
        ask("series-rules/", "DELETE", query = listOfNotNull("tvg_id" to rule.tvgId, rule.title?.let { "title" to it }, rule.guide?.let { "epg_source_id" to "$it" }))
    }
    private fun rule(guide: GuideKey, title: String, onlyNew: Boolean, more: kotlinx.serialization.json.JsonObjectBuilder.() -> Unit) = buildJsonObject {
        put("tvg_id", guide.tvgId); put("title", title); put("mode", if (onlyNew) "new" else "all")
        guide.source?.let { put("epg_source_id", it) }
        more()
    }

    // Channels

    /**
     * Dispatcharr's channel for one of the subscription, joined by the provider's own number for the stream: names repeat.
     * Null when it has the stream and no channel for it yet, which [creating] makes.
     */
    suspend fun channel(stream: Int, name: String, tvgId: String?, creating: Boolean): ServerChannel? {
        val known = best(streams("name", name), stream, name) ?: tvgId?.let { best(streams("tvg_id", it), stream, name) } ?: throw DispatcharrError.NoStream()
        val found = list(ask("channels/", query = listOf("name" to (known.name ?: name), "visibility_filter" to "all", "page" to "1", "page_size" to "1000")))
            .map(::serverChannel).firstOrNull { known.id in it.streams }
        if (found != null || !creating) return found
        return try {
            serverChannel(ask("channels/from-stream/", "POST", body = buildJsonObject { put("stream_id", known.id); put("channel_number", -1); putJsonArray("channel_profile_ids") { } }) as? JsonObject ?: throw DispatcharrError.NotDispatcharr())
        } catch (_: DispatcharrError.NotAllowed) { throw DispatcharrError.NeedsAdministrator() }
    }

    suspend fun guide(channel: ServerChannel): GuideKey? {
        val told = channel.epg?.let { runCatching { ask("epg/epgdata/$it/", root = "api/") }.getOrNull() } as? JsonObject ?: return null
        return told.text("tvg_id")?.let { GuideKey(it, told.int("epg_source")) }
    }

    /** The subscription's own name and number for what a channel plays. */
    suspend fun source(channel: Int): Pair<String?, Int?>? = list(ask("channels/$channel/streams/")).firstOrNull()?.let { val s = stream(it); s.name to s.provider }

    private class Stream(val id: Int, val name: String?, val provider: Int?, val isStale: Boolean)
    private suspend fun streams(field: String, value: String) = list(ask("streams/", query = listOf(field to value, "page_size" to "1000"))).map(::stream)
    /** The address it comes with holds the provider's login: only the number at its end is taken, and it is not kept. */
    private fun stream(json: JsonObject) = Stream(json.int("id") ?: 0, json.text("name"), json.int("stream_id") ?: streamNumber(json.text("url")), json.flag("is_stale") == true)
    private fun best(all: List<Stream>, provider: Int, name: String) = all.filter { it.provider == provider }.let { same -> same.firstOrNull { !it.isStale && it.name == name } ?: same.firstOrNull { !it.isStale } ?: same.firstOrNull() }
    private fun serverChannel(json: JsonObject) = ServerChannel(json.int("id") ?: 0, json.text("name"), json.int("epg_data_id"), (json["streams"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonPrimitive)?.contentOrNull?.toIntOrNull() ?: (it as? JsonObject)?.int("id") })

    // Asking

    private fun url(path: String, query: List<Pair<String, String>> = emptyList(), root: String = "api/channels/"): HttpUrl =
        base.newBuilder().addPathSegments(root + path).apply { query.forEach { (name, value) -> addQueryParameter(name, value) } }.build()

    private suspend fun ask(path: String, method: String = "GET", query: List<Pair<String, String>> = emptyList(), body: JsonObject? = null, root: String = "api/channels/", by: OkHttpClient = http): JsonElement? {
        val request = Request.Builder().url(url(path, query, root)).header("X-API-Key", link.key).header("Accept", "application/json")
            .method(method, body?.toString()?.toRequestBody(JSON) ?: if (method == "POST") "{}".toRequestBody(JSON) else null)
        return send(by, request.build())
    }

    companion object {
        private val JSON = "application/json".toMediaType()
        private const val ASSEMBLY_MS = 3_600_000L

        private suspend fun send(http: OkHttpClient, request: Request): JsonElement? {
            val answer = try { http.newCall(request).await() } catch (_: ServerError) { throw DispatcharrError.Unreachable() }
            return answer.use {
                when (it.code) {
                    in 200..299 -> Unit
                    401 -> throw DispatcharrError.KeyRefused()
                    403 -> throw DispatcharrError.NotAllowed()
                    in 502..504 -> throw DispatcharrError.Unreachable()
                    else -> throw DispatcharrError.Http(it.code)
                }
                val text = try { withContext(Dispatchers.IO) { it.body.string() } } catch (_: IOException) { throw DispatcharrError.Unreachable() }
                // The parser quotes what it read, and a reply can hold a login: only its kind goes on.
                if (text.isBlank()) return null
                // A web page is read as one loose word: another program answers at this address.
                try { Json.parseToJsonElement(text).takeIf { json -> json !is JsonPrimitive } } catch (_: IllegalArgumentException) { null } ?: throw DispatcharrError.NotDispatcharr()
            }
        }

        /** A name and a password give the account's key. One is made only when there is none: a new one would shut out every other app. */
        suspend fun key(address: String, name: String, password: String, http: OkHttpClient): String {
            val base = address.toHttpUrlOrNull() ?: throw DispatcharrError.NotDispatcharr()
            fun at(path: String) = Request.Builder().url(base.newBuilder().addPathSegments("api/accounts/$path/").build())
            val login = buildJsonObject { put("username", name); put("password", password) }
            val access = try { (send(http, at("token").post(login.toString().toRequestBody(JSON)).build()) as? JsonObject)?.text("access") } catch (_: DispatcharrError.KeyRefused) { throw DispatcharrError.WrongPassword() } catch (_: DispatcharrError.NotAllowed) { throw DispatcharrError.WrongPassword() }
                ?: throw DispatcharrError.NotDispatcharr()
            suspend fun ask(request: Request.Builder) = (send(http, request.header("Authorization", "Bearer $access").build()) as? JsonObject)?.text("key")
            return ask(at("api-keys").get()) ?: ask(at("api-keys/generate").post("{}".toRequestBody(JSON))) ?: throw DispatcharrError.NotDispatcharr()
        }

        internal fun time(ms: Long) = Instant.ofEpochMilli(ms).truncatedTo(ChronoUnit.SECONDS).toString()
        internal fun time(text: String?): Long? = text?.let { runCatching { OffsetDateTime.parse(it.trim().replace(' ', 'T')).toInstant().toEpochMilli() }.getOrNull() }

        /** A list, whole or as the first page of one. */
        private fun list(json: JsonElement?): List<JsonObject> = ((json as? JsonObject)?.get("results") ?: json).let { it as? JsonArray }.orEmpty().filterIsInstance<JsonObject>()

        internal fun recording(json: JsonObject, rules: List<SeriesRule>, now: Long): ServerRecording? {
            val id = json.int("id") ?: return null
            // The programme's own times: the server adds its margins, and moves the start of one asked for midway.
            val more = json.inside("custom_properties"); val programme = more?.inside("program")
            val from = time(json.text("start_time")) ?: return null
            val to = time(json.text("end_time")) ?: return null
            val status = more?.text("status")
            val isReady = more?.flag("remux_success") ?: if (more?.text("file_url")?.endsWith("/file/") == true) true else null
            val state = when (status) {
                "recording" -> ServerRecording.State.RUNNING
                "completed", "stopped", "interrupted" -> when (isReady) {
                    true -> ServerRecording.State.READY
                    false -> ServerRecording.State.FAILED
                    null -> if (now - minOf(time(more.text("stopped_at")) ?: to, to) < ASSEMBLY_MS) ServerRecording.State.PREPARING else ServerRecording.State.FAILED
                }
                "failed" -> ServerRecording.State.FAILED
                // Its time went by and the server never began it.
                else -> if (to <= now) ServerRecording.State.FAILED else if (from <= now) ServerRecording.State.RUNNING else ServerRecording.State.TO_COME
            }
            return ServerRecording(
                id, programme?.text("title").orEmpty(), programme?.text("sub_title"), time(programme?.text("start_time")) ?: from, time(programme?.text("end_time")) ?: to, state,
                more?.text("tribune_channel"), json.int("channel") ?: 0, bytes = more?.text("bytes_written")?.toLongOrNull(), isCutShort = status == "interrupted",
                rule = programme?.let { p -> rules.firstOrNull { it.covers(p.text("tvg_id"), p.text("title"), p.int("epg_source_id")) } },
            )
        }

        /** The provider's number of a stream, at the end of `/live/name/password/123.ts`. */
        internal fun streamNumber(address: String?): Int? {
            val parts = address?.toHttpUrlOrNull()?.pathSegments?.filter { it.isNotEmpty() } ?: return null
            val own = if (parts.size == 4 && parts[0] == "live") parts.drop(1) else parts
            return if (own.size == 3) own[2].substringBeforeLast('.').toIntOrNull() else null
        }
        /** The same for a channel of this app. */
        fun streamNumber(channel: Channel): Int? = if (channel.url != null) streamNumber(channel.url) else if (channel.id.startsWith("xc")) channel.id.drop(2).takeWhile { it.isDigit() }.toIntOrNull() else null
    }
}
