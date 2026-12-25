// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.encodeToString
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.util.concurrent.TimeUnit

/** A signed-in server. The token is kept encrypted, see [AccountStore]; the password is never kept. */
@Serializable data class Account(
    val serverUrl: String, val serverId: String, val serverName: String, val userId: String, val userName: String, val token: String,
    /** An account kept before there was a choice is Emby's. */
    val kind: ServerKind = ServerKind.EMBY,
    /** Plex's own account, which finds the server again when its address changes. */
    val plexToken: String? = null,
)
enum class ServerKind(val title: String) { EMBY("Emby"), JELLYFIN("Jellyfin"), PLEX("Plex") }

/** What Emby Connect can answer besides [ServerError]. */
sealed class ConnectError : Exception() {
    class WrongPassword : ConnectError()
    class Unavailable : ConnectError()
    class NoServers : ConnectError()
    class ServerUnreachable : ConnectError()
    class NotLinked : ConnectError()
}

/** A server linked to an Emby Connect account, with the addresses to try, best first. */
data class ConnectServer(val systemId: String, val name: String, val accessKey: String, val connectUserId: String, val addresses: List<HttpUrl>)

/** The two ways into a server: its address with a name and password, or an Emby Connect account. */
class EmbySignIn(
    private val http: OkHttpClient, private val device: Device,
    private val connectService: HttpUrl = "https://connect.emby.media/service/".toHttpUrl(),
    private val quickConnectWaitMs: Long = 3_000,
) {
    /** Away from home the local address never answers, so nobody waits long for it. */
    private val quick = http.newBuilder().callTimeout(12, TimeUnit.SECONDS).build()

    suspend fun withPassword(address: String, username: String, password: String): Account {
        val tries = EmbyClient.candidates(address)
        val (client, info) = firstAnswer(tries) { true }
        return account(client, info, client.signIn(username.trim(), password), username)
    }

    private fun account(client: EmbyClient, info: PublicSystemInfo, auth: AuthResult, username: String): Account {
        val token = auth.accessToken ?: throw ServerError.WrongPassword()
        val userId = auth.user?.id ?: throw ServerError.WrongPassword()
        if (auth.serverId != info.id) throw ServerError.NotEmby()
        return Account(client.base.toString(), info.id!!, info.serverName ?: if (info.kind == ServerKind.JELLYFIN) "Jellyfin" else "Emby", userId, auth.user.name ?: username, token, info.kind)
    }

    /** Jellyfin's sign-in without a password: hands [show] a code to approve on a device already signed in, then waits for it. */
    suspend fun withQuickConnect(address: String, show: (String) -> Unit): Account {
        val (client, info) = firstAnswer(EmbyClient.candidates(address)) { true }
        if (info.kind != ServerKind.JELLYFIN) throw ServerError.NoQuickConnect()
        val started = try { client.post<QuickConnect>("QuickConnect/Initiate", "{}") } catch (_: ServerError.SignedOut) { throw ServerError.NoQuickConnect() }
        val secret = started.secret ?: throw ServerError.NoQuickConnect()
        show(started.code ?: throw ServerError.NoQuickConnect())
        do {
            delay(quickConnectWaitMs)
            // A code that ran out is a 404.
            val now = try { client.get<QuickConnect>("QuickConnect/Connect", "Secret" to secret) } catch (_: ServerError.NotFound) { throw ServerError.CodeExpired() }
        } while (!now.authenticated)
        return account(client, info, client.post("Users/AuthenticateWithQuickConnect", EmbyJson.encodeToString(QuickConnectRequest(secret))), "")
    }

    /** All the addresses at once, in order of preference, so a dead one costs a single wait. */
    private suspend fun firstAnswer(addresses: List<HttpUrl>, accept: (PublicSystemInfo) -> Boolean): Pair<EmbyClient, PublicSystemInfo> = coroutineScope {
        val probes = addresses.map { address ->
            val probe = EmbyClient(address, null, device, quick)
            EmbyClient(address, null, device, http) to async { runCatching { probe.checkServer() } }
        }
        var failure: Throwable = ServerError.Unreachable()
        for ((client, probe) in probes) {
            val answer = probe.await()
            val info = answer.getOrNull()
            if (info != null && accept(info)) { coroutineContext.cancelChildren(); return@coroutineScope client to info }
            // "Wrong server" says more than "no answer".
            answer.exceptionOrNull()?.let { if (it !is ServerError.Unreachable) failure = it }
        }
        throw failure
    }

    // Emby Connect. Reference: https://dev.emby.media/doc/restapi/Emby-Connect.html

    @Serializable private data class ConnectUser(val id: String? = null)
    @Serializable private data class ConnectAuth(
        val user: ConnectUser? = null, val accessToken: String? = null, val connectUserId: String? = null, val connectAccessToken: String? = null,
    )
    @Serializable private data class LinkedServer(
        val systemId: String? = null, val name: String? = null, val accessKey: String? = null, val url: String? = null, val localAddress: String? = null,
    )

    /** The servers of an Emby Connect account. Neither the password nor the Connect token is kept. */
    suspend fun connectServers(email: String, password: String): List<ConnectServer> {
        val form = FormBody.Builder().add("nameOrEmail", email.trim()).add("rawpw", password).build()
        val auth: ConnectAuth = connect(Request.Builder().url(connectService.resolve("user/authenticate")!!).post(form))
        val userId = auth.user?.id ?: auth.connectUserId ?: throw ConnectError.Unavailable()
        val token = auth.accessToken ?: auth.connectAccessToken ?: throw ConnectError.Unavailable()
        val list = connectService.resolve("servers")!!.newBuilder().addQueryParameter("userId", userId).build()
        val linked: List<LinkedServer> = connect(Request.Builder().url(list).header("X-Connect-UserToken", token))
        return linked.mapNotNull { server ->
            if (server.systemId.isNullOrEmpty() || server.accessKey.isNullOrEmpty()) return@mapNotNull null
            // The remote address first: only one is kept, and that one also works away from home.
            val addresses = listOfNotNull(server.url, server.localAddress).mapNotNull { it.toHttpUrlOrNull()?.let(EmbyClient::normalized) }.distinct()
            ConnectServer(server.systemId, server.name ?: "Emby", server.accessKey, userId, addresses)
        }.ifEmpty { throw ConnectError.NoServers() }
    }

    private suspend inline fun <reified T> connect(request: Request.Builder): T = withContext(Dispatchers.IO) {
        // Without X-Application the service answers 403.
        val built = request.header("X-Application", "Tribune/${BuildConfig.VERSION_NAME}").header("Accept", "application/json").build()
        val answer = try { quick.newCall(built).await() } catch (_: ServerError) { throw ConnectError.Unavailable() }
        answer.use {
            when (it.code) {
                in 200..299 -> try {
                    EmbyJson.decodeFromString<T>(it.body.string())
                } catch (_: SerializationException) {
                    throw ConnectError.Unavailable()
                } catch (_: IOException) {
                    throw ConnectError.Unavailable()
                }
                // An unknown account is a 404.
                400, 401, 403, 404 -> throw ConnectError.WrongPassword()
                else -> throw ConnectError.Unavailable()
            }
        }
    }

    suspend fun withConnect(server: ConnectServer): Account {
        // Another server can sit at the same private address on another network: it must not get the key.
        val (client, info) = try {
            firstAnswer(server.addresses) { it.id == server.systemId && it.kind == ServerKind.EMBY }
        } catch (_: ServerError.Unreachable) {
            throw ConnectError.ServerUnreachable()
        }
        val exchange = try {
            // The one call where Emby wants its key in X-Emby-Token.
            client.decode<ConnectExchange>(client.send(
                "GET", "Connect/Exchange", listOf("format" to "json", "ConnectUserId" to server.connectUserId),
                headers = mapOf("X-Emby-Token" to server.accessKey),
            ))
        } catch (e: ServerError) {
            throw if (e is ServerError.SignedOut || e is ServerError.NotFound) ConnectError.NotLinked() else e
        }
        val token = exchange.accessToken ?: throw ConnectError.NotLinked()
        val userId = exchange.localUserId ?: throw ConnectError.NotLinked()
        val user: EmbyUser = EmbyClient(client.base, token, device, http).get("Users/$userId")
        return Account(client.base.toString(), server.systemId, info.serverName ?: server.name, userId, user.name.orEmpty(), token)
    }
}
