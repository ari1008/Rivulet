// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonArray
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.util.concurrent.TimeUnit

/** What plex.tv can answer besides [ServerError]. */
sealed class PlexError : Exception() {
    class Unavailable : PlexError()
    class NoServers : PlexError()
    class ServerUnreachable : PlexError()
    class WrongPin : PlexError()
}

/** The way into Plex: a code typed on plex.tv, then the servers of that account. No password is ever typed here. */
class PlexSignIn(
    private val http: OkHttpClient, servers: OkHttpClient, private val device: Device,
    private val service: HttpUrl = "https://plex.tv/api/v2/".toHttpUrl(), private val waitMs: Long = 2_000,
) {
    /** Most of a server's addresses never answer from where the device is. */
    private val quick = servers.newBuilder().callTimeout(6, TimeUnit.SECONDS).build()

    suspend fun code(): PlexPin = ask("POST", "pins")
    /** Waits until the code was typed, and gives the account's token. */
    suspend fun approved(pin: PlexPin): String {
        while (true) {
            delay(waitMs)
            val now: PlexPin = try { ask("GET", "pins/${pin.id}") }
                catch (_: ServerError.NotFound) { throw ServerError.CodeExpired() }
                // Someone typing a code on a phone loses the network for a moment: that is no reason to start again.
                catch (_: PlexError.Unavailable) { continue }
            now.authToken?.ifEmpty { null }?.let { return it }
        }
    }

    /** Who shares the account. Alone, there is nobody to choose. */
    suspend fun members(token: String): List<PlexMember> = runCatching {
        val text = text("GET", "home/users", token)
        if (PlexJson.parseToJsonElement(text) is JsonArray) PlexJson.decodeFromString<List<PlexMember>>(text) else PlexJson.decodeFromString<PlexMembers>(text).users
    }.getOrDefault(emptyList())

    /** The token of one of them: what they watched and may see is their own. */
    suspend fun enter(member: PlexMember, pin: String?, token: String): String = try {
        ask<PlexMe>("POST", "home/users/${member.uuid}/switch", token, listOfNotNull(pin?.ifEmpty { null }?.let { "pin" to it })).authToken ?: throw PlexError.Unavailable()
    } catch (_: ServerError.SignedOut) { throw PlexError.WrongPin() }

    suspend fun servers(token: String): List<PlexDevice> =
        ask<List<PlexDevice>>("GET", "resources", token, listOf("includeHttps" to "1", "includeRelay" to "1")).filter { it.isServer && it.accessToken != null }

    suspend fun account(server: PlexDevice, token: String): Account {
        val me: PlexMe = ask("GET", "user", token)
        val address = reach(server) ?: throw PlexError.ServerUnreachable()
        return Account(
            address.toString(), server.clientIdentifier, server.name.ifEmpty { "Plex" }, me.uuid ?: throw PlexError.Unavailable(),
            me.friendlyName?.ifEmpty { null } ?: me.title?.ifEmpty { null } ?: me.username.orEmpty(), server.accessToken!!, ServerKind.PLEX, token,
        )
    }

    /** The same server from where the device is now, or null when it answers nowhere. */
    suspend fun again(account: Account): Account? {
        val server = servers(account.plexToken ?: return null).firstOrNull { it.clientIdentifier == account.serverId } ?: return null
        return account.copy(serverUrl = (reach(server) ?: return null).toString(), token = server.accessToken!!)
    }

    /** Asks every address at once and keeps the best that answers: at home first, Plex's own slow relay last. */
    private suspend fun reach(server: PlexDevice): HttpUrl? = coroutineScope {
        val tries = addresses(server).map { address -> async { address.takeIf { isThere(it, server.clientIdentifier) } } }
        tries.firstNotNullOfOrNull { it.await() }.also { coroutineContext.cancelChildren() }
    }

    /** Another server can sit at the same private address on another network. No token is sent before this. */
    private suspend fun isThere(address: HttpUrl, id: String): Boolean = runCatching {
        withContext(Dispatchers.IO) {
            quick.newCall(Request.Builder().url(address.newBuilder().addPathSegment("identity").build()).header("Accept", "application/json").build()).await()
                .use { it.isSuccessful && PlexJson.decodeFromString<PlexAnswer>(it.body.string()).box.machineIdentifier == id }
        }
    }.getOrDefault(false)

    private suspend inline fun <reified T> ask(method: String, path: String, token: String? = null, query: List<Pair<String, String>> = emptyList()): T =
        try { PlexJson.decodeFromString<T>(text(method, path, token, query)) } catch (_: SerializationException) { throw PlexError.Unavailable() }

    private suspend fun text(method: String, path: String, token: String? = null, query: List<Pair<String, String>> = emptyList()): String = withContext(Dispatchers.IO) {
        val url = service.newBuilder().addPathSegments(path).apply { query.forEach { (n, v) -> addQueryParameter(n, v) } }.build()
        val request = Request.Builder().url(url).method(method, if (method == "POST") ByteArray(0).toRequestBody() else null).header("Accept", "application/json")
        PlexRoute.names(device).forEach { (n, v) -> request.header(n, v) }
        if (token != null) request.header("X-Plex-Token", token)
        try {
            http.newCall(request.build()).await().use {
                when (it.code) {
                    in 200..299 -> it.body.string()
                    401, 403 -> throw ServerError.SignedOut()
                    404 -> throw ServerError.NotFound()
                    else -> throw PlexError.Unavailable()
                }
            }
        } catch (_: IOException) { throw PlexError.Unavailable() } catch (_: ServerError.Unreachable) { throw PlexError.Unavailable() } catch (_: ServerError.Certificate) { throw PlexError.Unavailable() }
    }

    /** Leaves the account's list of devices. */
    suspend fun signOut(account: Account) { runCatching { text("DELETE", "users/signout", account.plexToken ?: return) } }

    companion object {
        /** The page where the code goes, already filled in. */
        fun page(code: String) = "https://www.plex.tv/link/?pin=$code"

        /** The addresses to try, best first. Some routers refuse Plex's own names, so at home the bare address is tried too. */
        fun addresses(server: PlexDevice): List<HttpUrl> {
            val (relayed, direct) = server.connections.partition { it.relay }
            val (home, away) = direct.partition { it.local }
            return (home.flatMap { listOf(it.uri, "http://${it.address}:${it.port}") } + away.sortedByDescending { it.uri.startsWith("https") }.map { it.uri } + relayed.map { it.uri })
                .mapNotNull { it.toHttpUrlOrNull() }.distinct()
        }
    }
}
