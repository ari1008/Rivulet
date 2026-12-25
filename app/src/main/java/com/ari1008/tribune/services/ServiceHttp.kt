// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.services

import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.await
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNamingStrategy
import okhttp3.Headers
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request

/** Why a service outside the server did not answer, in the terms the screens explain. */
sealed class ServiceError(message: String? = null) : Exception(message) {
    class Unreachable : ServiceError()
    class Certificate : ServiceError()
    /** The key or the account is refused. */
    class WrongAccount : ServiceError()
    /** No more questions for now. */
    class Limit(val waitSeconds: Long? = null) : ServiceError()
    class Http(val status: Int) : ServiceError("HTTP $status")
    /** An answer that is not what the service sends: another site, or a sign-in page. */
    class Unreadable : ServiceError()
    /** One service's own reason, in its own words. */
    open class Explained(val text: Int, val details: List<Any> = emptyList()) : ServiceError()
}

val ServiceJson = Json { ignoreUnknownKeys = true; coerceInputValues = true; explicitNulls = false }

/** For the services that write "poster_path". */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
val SnakeJson = Json { ignoreUnknownKeys = true; coerceInputValues = true; explicitNulls = false; namingStrategy = JsonNamingStrategy.SnakeCase }

/** Asks the services a person connects: ratings, requests, tracking. A key can ride in an address, so no address is kept nor written anywhere. */
class ServiceHttp(private val http: OkHttpClient) {
    class Answer(val status: Int, val text: String, val headers: Headers, /** After any redirection. */ val url: HttpUrl) {
        /** Throws what the status means, for the services with no meaning of their own for one. */
        fun checked(): Answer = when (status) {
            in 200..299 -> this
            401, 403 -> throw ServiceError.WrongAccount()
            429 -> throw ServiceError.Limit(headers["Retry-After"]?.toLongOrNull())
            else -> throw ServiceError.Http(status)
        }
        inline fun <reified T> read(json: Json = ServiceJson): T = try { json.decodeFromString<T>(text) } catch (_: SerializationException) { throw ServiceError.Unreadable() } catch (_: IllegalArgumentException) { throw ServiceError.Unreadable() }
    }

    suspend fun ask(request: Request): Answer = withContext(Dispatchers.IO) {
        val named = request.newBuilder().header("User-Agent", "Tribune/${BuildConfig.VERSION_NAME}").build()
        try {
            http.newCall(named).await().use { Answer(it.code, it.body.string(), it.headers, it.request.url) }
        } catch (_: IOException) { throw ServiceError.Unreachable() } catch (e: ServerError) { throw if (e is ServerError.Certificate) ServiceError.Certificate() else ServiceError.Unreachable() }
    }

    companion object {
        /** What is null is left out. */
        fun url(address: String, vararg query: Pair<String, String?>): HttpUrl =
            address.toHttpUrl().newBuilder().apply { for ((name, value) in query) if (value != null) addQueryParameter(name, value) }.build()
    }
}
