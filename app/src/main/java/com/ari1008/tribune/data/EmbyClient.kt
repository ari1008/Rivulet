// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.encodeToString
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.net.URLEncoder
import javax.net.ssl.SSLException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Why a request to a server failed, in the terms the screens explain. */
sealed class ServerError(message: String? = null) : Exception(message) {
    class Unreachable : ServerError()
    class Certificate : ServerError()
    class NotEmby : ServerError()
    class TooOld(val version: String, val kind: ServerKind) : ServerError()
    class WrongPassword : ServerError()
    /** The server's own words: a locked or disabled account. */
    class Refused(val reason: String) : ServerError()
    class SignedOut : ServerError()
    /** The server has no Quick Connect, or its owner turned it off. */
    class NoQuickConnect : ServerError()
    class CodeExpired : ServerError()
    class NotFound : ServerError()
    /** Signed in, but without the right to do this. */
    class NotAllowed : ServerError()
    class NotPlayable : ServerError()
    class Http(val status: Int) : ServerError("HTTP $status")
}

/** Who is asking: Emby lists it among its devices. */
data class Device(val id: String, val name: String)

/** Waits for the answer without holding a thread, and gives the call up when the screen goes away. */
suspend fun Call.await(): Response = suspendCancellableCoroutine { waiting ->
    waiting.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) {
            if (!waiting.isCancelled) waiting.resumeWithException(if (e is SSLException) ServerError.Certificate() else ServerError.Unreachable())
        }
        override fun onResponse(call: Call, response: Response) = waiting.resume(response) { _, r, _ -> r.close() }
    })
}

/** One Emby or Jellyfin server: its address, the sign-in header and JSON both ways. What to ask is in [EmbyServer]. */
class EmbyClient(val base: HttpUrl, val token: String?, private val device: Device, private val http: OkHttpClient, private val kind: ServerKind = ServerKind.EMBY) {
    /** The only sign-in header. `X-Emby-Token` must not be sent too: it wins over this one. */
    private val authorization = buildString {
        append("MediaBrowser Client=\"Tribune\", Device=\"${encoded(device.name)}\", DeviceId=\"${device.id}\", Version=\"${BuildConfig.VERSION_NAME}\"")
        if (token != null) append(", Token=\"$token\"")
    }

    /** Keeps the path of a reverse proxy as typed, and never adds `/emby`. */
    fun url(path: String, query: List<Pair<String, String>> = emptyList()): HttpUrl =
        base.newBuilder().addPathSegments(path).apply { query.forEach { (name, value) -> addQueryParameter(name, value) } }.build()

    /** The player sends no headers, so the token rides in the address. Never log it. */
    fun streamUrl(path: String, query: List<Pair<String, String>>): String =
        url(path, query + listOfNotNull(token?.let { (if (kind == ServerKind.JELLYFIN) "ApiKey" else "api_key") to it })).toString()

    /** For a file fetched outside of here: the token stays in the header. */
    fun request(path: String, query: List<Pair<String, String>> = emptyList()): Request.Builder =
        Request.Builder().url(url(path, query)).header("Authorization", authorization)

    /** An address the server gave without its host. */
    fun resolve(serverRelative: String): String = base.toString().trimEnd('/') + "/" + serverRelative.trimStart('/')

    suspend inline fun <reified T> get(path: String, vararg query: Pair<String, String?>): T =
        decode(send("GET", path, query.mapNotNull { (n, v) -> v?.let { n to it } }))

    suspend inline fun <reified T> post(path: String, body: String): T = decode(send("POST", path, body = body))

    inline fun <reified T> decode(text: String): T = try {
        EmbyJson.decodeFromString<T>(text)
    } catch (_: SerializationException) {
        throw ServerError.NotEmby()
    } catch (_: IllegalArgumentException) {
        throw ServerError.NotEmby()
    }

    suspend fun send(
        method: String, path: String, query: List<Pair<String, String>> = emptyList(), body: String? = null,
        headers: Map<String, String> = emptyMap(),
    ): String {
        val (status, text) = exchange(method, path, query, body, headers)
        when (status) {
            in 200..299 -> return text
            401, 403 -> throw ServerError.SignedOut()
            404 -> throw ServerError.NotFound()
            else -> throw ServerError.Http(status)
        }
    }

    suspend fun lines(url: HttpUrl): List<String> = withContext(Dispatchers.IO) {
        http.newCall(Request.Builder().url(url).build()).await().use {
            if (it.code == 404) throw ServerError.NotFound()
            if (!it.isSuccessful) throw ServerError.Http(it.code)
            try { it.body.string().lines().map(String::trim).filter(String::isNotEmpty) } catch (_: IOException) { throw ServerError.Unreachable() }
        }
    }

    private suspend fun exchange(
        method: String, path: String, query: List<Pair<String, String>>, body: String?, headers: Map<String, String> = emptyMap(),
    ): Pair<Int, String> = withContext(Dispatchers.IO) {
        val content: RequestBody? = body?.toRequestBody(JSON) ?: if (method == "POST") EMPTY else null
        val request = Request.Builder().url(url(path, query)).method(method, content)
            .header("Authorization", authorization).header("Accept", "application/json")
            .apply { headers.forEach { (n, v) -> header(n, v) } }.build()
        http.newCall(request).await().use {
            try { it.code to it.body.string() } catch (_: IOException) { throw ServerError.Unreachable() }
        }
    }

    /** A refused password is never tried again: ten failures lock the account for a minute. */
    suspend fun signIn(username: String, password: String): AuthResult {
        val (status, text) = exchange("POST", "Users/AuthenticateByName", emptyList(), EmbyJson.encodeToString(AuthRequest(username, password)))
        return when (status) {
            in 200..299 -> decode(text)
            401 -> throw ServerError.WrongPassword()
            403 -> throw ServerError.Refused(text.trim().take(200))
            404 -> throw ServerError.NotEmby()
            else -> throw ServerError.Http(status)
        }
    }

    /** Checks the address before any password is sent. The make is read here: both would accept the same sign-in. */
    suspend fun checkServer(): PublicSystemInfo {
        val info = try {
            get<PublicSystemInfo>("System/Info/Public")
        } catch (e: ServerError) {
            throw if (e is ServerError.Unreachable || e is ServerError.Certificate) e else ServerError.NotEmby()
        }
        val version = info.version.orEmpty()
        if (info.id.isNullOrEmpty() || !(info.kind == ServerKind.JELLYFIN || isEmbyVersion(version))) throw ServerError.NotEmby()
        if (!isSupported(version, info.kind)) throw ServerError.TooOld(version, info.kind)
        return info
    }

    companion object {
        private val JSON = "application/json".toMediaType()
        private val EMPTY = ByteArray(0).toRequestBody()

        private fun encoded(text: String) = URLEncoder.encode(text, "UTF-8").replace("+", "%20")

        /** Emby writes four numbers and starts with 4; Jellyfin writes three. */
        fun isEmbyVersion(version: String): Boolean {
            val parts = version.split(".").map { it.toIntOrNull() }
            return parts.size == 4 && null !in parts && parts[0] == 4
        }

        /** The oldest versions Rivulet was measured on. */
        fun isSupported(version: String, kind: ServerKind = ServerKind.EMBY): Boolean {
            val parts = version.split(".").map { it.toIntOrNull() ?: return false }
            return compareValuesBy(parts, if (kind == ServerKind.JELLYFIN) listOf(10, 10, 0) else listOf(4, 8, 11, 0), { it.getOrElse(0) { 0 } }, { it.getOrElse(1) { 0 } }, { it.getOrElse(2) { 0 } }) >= 0
        }

        /**
         * What to try for an address as people type or paste it. "http://nas:8096/web/index.html#!/home" is
         * "http://nas:8096"; with no scheme, https goes first when there is no port to tell.
         */
        fun candidates(typed: String): List<HttpUrl> {
            val text = typed.trim()
            if (text.isEmpty()) return emptyList()
            val urls = if ("://" in text) listOf(text) else {
                val host = text.substringBefore('/')
                val path = text.removePrefix(host)
                val hasPort = Regex(":\\d+$").containsMatchIn(host)
                if (hasPort) listOf("http://$text", "https://$text") else listOf("https://$text", "http://$host:8096$path", "http://$text")
            }
            return urls.mapNotNull { it.toHttpUrlOrNull()?.let(::normalized) }.distinct()
        }

        fun normalized(url: HttpUrl): HttpUrl {
            val parts = url.pathSegments.filter { it.isNotEmpty() }
            val web = parts.lastIndexOf("web")
            val kept = if (web >= 0) parts.take(web) else parts
            return url.newBuilder().encodedPath("/").query(null).fragment(null).build()
                .let { if (kept.isEmpty()) it else it.newBuilder().addPathSegments(kept.joinToString("/")).build() }
        }
    }
}

fun String.asHttpUrl(): HttpUrl = toHttpUrl()
