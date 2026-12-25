// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import com.ari1008.tribune.data.await
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.serialization.DeserializationStrategy
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.decodeFromStream
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException

/** Public services write what they like: fields they add or change must not cost the rest. */
val SportJson = Json { ignoreUnknownKeys = true; isLenient = true; coerceInputValues = true; explicitNulls = false }

/** A list where an element that cannot be read is dropped, not the whole answer. */
class LenientList<T>(private val element: KSerializer<T>) : KSerializer<List<T>> {
    private val list = ListSerializer(element)
    override val descriptor = list.descriptor
    override fun serialize(encoder: Encoder, value: List<T>) = list.serialize(encoder, value)
    override fun deserialize(decoder: Decoder): List<T> {
        val json = decoder as JsonDecoder
        return (json.decodeJsonElement() as? JsonArray)?.mapNotNull { runCatching { json.json.decodeFromJsonElement(element, it) }.getOrNull() }.orEmpty()
    }
}

class SportsError(val status: Int) : IOException("status $status")

/**
 * Asks the public sources, each address once at a time, and keeps the answers for as long as they are worth.
 * With [reusesOldAnswers], the last answer of a source that stopped answering beats an error. Not where a score's age is told.
 */
class SportsHttp(private val http: OkHttpClient, private val reusesOldAnswers: Boolean = true) {
    private class Entry(val value: Any, val expires: Long)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val kept = object : LinkedHashMap<String, Entry>(32, 0.75f, true) {
        override fun removeEldestEntry(eldest: Map.Entry<String, Entry>) = size > 90
    }
    private val running = HashMap<String, Deferred<Any>>()
    private val nextTurn = HashMap<String, Long>()

    /** [spacing] is the least time between two requests to the host, for sources that ration them. */
    @Suppress("UNCHECKED_CAST")
    suspend fun <T : Any> json(address: String, type: DeserializationStrategy<T>, maxAge: Long, spacing: Long = 0): T {
        val task = synchronized(this) {
            kept[address]?.let { if (it.expires > System.currentTimeMillis()) return it.value as T }
            // Goes on when who asked leaves: the next one finds the answer.
            running.getOrPut(address) {
                scope.async {
                    try {
                        load(address, type, spacing).also { synchronized(this@SportsHttp) { kept[address] = Entry(it, System.currentTimeMillis() + maxAge) } }
                    } finally { synchronized(this@SportsHttp) { running -= address } }
                }
            }
        }
        return try { task.await() as T } catch (e: CancellationException) { throw e } catch (e: Exception) {
            val old = synchronized(this) { kept[address] }
            if (reusesOldAnswers && old != null) old.value as T else throw e
        }
    }

    @OptIn(ExperimentalSerializationApi::class)
    private suspend fun load(address: String, type: DeserializationStrategy<Any>, spacing: Long): Any {
        delay(turn(address, spacing))
        // Names the app and nobody: these are public services.
        return http.newCall(Request.Builder().url(address).header("User-Agent", "Tribune").build()).await().use { answer ->
            if (!answer.isSuccessful) throw SportsError(answer.code)
            try { SportJson.decodeFromStream(type, answer.body.byteStream()) } catch (e: IllegalArgumentException) { throw IOException("unreadable") }
        }
    }

    private fun turn(address: String, spacing: Long): Long = if (spacing <= 0) 0 else synchronized(this) {
        val host = address.substringAfter("://").substringBefore('/')
        val now = System.currentTimeMillis()
        val turn = maxOf(nextTurn[host] ?: 0, now)
        nextTurn[host] = turn + spacing
        turn - now
    }
}
