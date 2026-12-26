// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.manage

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.owner
import com.ari1008.tribune.requests.RequestCenter
import com.ari1008.tribune.requests.SeerrRequest
import com.ari1008.tribune.requests.SeerrTitle
import com.ari1008.tribune.services.ServiceError
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** What the first person runs for everyone: the servers' users, who watches what, and the requests to answer. */
class HomeManager(private val accounts: () -> List<Account>, private val open: (Account) -> ServerAdmin, private val requests: () -> RequestCenter) {
    class Pending(val request: SeerrRequest, val title: SeerrTitle)
    data class Server(val admin: ServerAdmin, val users: List<ServerUser> = emptyList(), val watching: List<Watching> = emptyList(), val hasLoaded: Boolean = false, val error: ServerError? = null)
    data class State(
        /** The servers where the person here is an administrator. */ val servers: List<Server> = emptyList(),
        /** Whether their Seerr account may answer requests. */ val answers: Boolean = false, val pending: List<Pending> = emptyList(), val requestError: ServiceError? = null,
    ) {
        /** For anyone else the page does not exist. */
        val isOffered get() = servers.isNotEmpty() || answers
        fun user(owner: String, id: String) = servers.firstOrNull { it.admin.account.owner == owner }?.let { server -> server.users.firstOrNull { it.id == id }?.let { server to it } }
    }
    private val _state = MutableStateFlow(State())
    val state = _state.asStateFlow()

    /** Asks each server and Seerr what the person here may do. One out of reach keeps the answer it gave before. */
    suspend fun look() = coroutineScope {
        val before = _state.value.servers.associateBy { it.admin.account }
        val rights = async { mayAnswer() }
        val servers = accounts().filter { it.kind != ServerKind.PLEX }.map { account -> async {
            val old = before[account]
            val admin = old?.admin ?: open(account)
            try { if (admin.isAllowed()) old ?: Server(admin) else null } catch (_: ServerError) { old }
        } }.awaitAll().filterNotNull()
        val answers = rights.await()
        _state.update { it.copy(servers = servers, answers = answers, pending = if (answers) it.pending else emptyList()) }
    }
    private suspend fun mayAnswer() = try { requests().client?.me()?.canManageRequests ?: false } catch (_: ServiceError) { _state.value.answers }

    suspend fun load() = coroutineScope {
        look()
        val asked = async { loadRequests() }
        _state.value.servers.map { it.admin }.map { admin -> async {
            try { val users = admin.users(); val watching = admin.watching(); change(admin) { it.copy(users = users, watching = watching, hasLoaded = true, error = null) } }
            catch (e: ServerError) { change(admin) { it.copy(hasLoaded = true, error = refused(e)) } }
        } }.awaitAll()
        asked.await()
    }
    /** Who is watching, asked again while the page is open. */
    suspend fun refresh() = coroutineScope {
        _state.value.servers.map { it.admin }.map { admin -> async { try { val watching = admin.watching(); change(admin) { it.copy(watching = watching) } } catch (_: ServerError) {} } }.awaitAll()
        Unit
    }

    suspend fun allow(admin: ServerAdmin, user: ServerUser, permission: ServerUser.Permission, isOn: Boolean) = keep(admin) { admin.allow(user, permission, isOn) }
    suspend fun disable(admin: ServerAdmin, user: ServerUser, isOff: Boolean) = keep(admin) { admin.disable(user, isOff) }
    suspend fun limit(admin: ServerAdmin, user: ServerUser, streams: Int?) = keep(admin) { admin.limit(user, streams) }
    private suspend fun keep(admin: ServerAdmin, work: suspend () -> ServerUser) {
        val changed = try { work() } catch (e: ServerError) { throw refused(e) }
        change(admin) { server -> server.copy(users = server.users.map { if (it.id == changed.id) changed else it }) }
    }
    suspend fun add(admin: ServerAdmin, name: String, password: String) {
        try { admin.add(name.trim(), password) } catch (e: ServerError) { throw refused(e) }
        val users = admin.users()
        change(admin) { it.copy(users = users) }
    }
    private fun change(admin: ServerAdmin, how: (Server) -> Server) = _state.update { state -> state.copy(servers = state.servers.map { if (it.admin === admin) how(it) else it }) }
    /** Nobody was signed out: the server did not allow this. */
    private fun refused(error: ServerError) = if (error is ServerError.SignedOut) ServerError.NotAllowed() else error

    private suspend fun loadRequests() = coroutineScope {
        val client = requests().client?.takeIf { _state.value.answers } ?: return@coroutineScope
        try {
            val asked = client.pending()
            val titles = asked.map { it.key }.distinct().map { key -> async { key to try { client.title(key) } catch (_: ServiceError) { null } } }.awaitAll().toMap()
            _state.update { it.copy(pending = asked.mapNotNull { request -> titles[request.key]?.let { title -> Pending(request, title) } }, requestError = null) }
        } catch (e: ServiceError) { _state.update { it.copy(requestError = e) } }
    }
    suspend fun answer(pending: Pending, accept: Boolean) {
        val client = requests().client ?: return
        client.answer(pending.request.id, accept)
        _state.update { state -> state.copy(pending = state.pending.filter { it.request.id != pending.request.id }) }
    }
}
