// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.people.Viewer
import com.ari1008.tribune.catalog.CatalogEntry
import com.ari1008.tribune.catalog.SearchRank
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.Vault
import com.ari1008.tribune.services.IdeaList
import com.ari1008.tribune.services.MdbList
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceJson
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

/** The signed-in Seerr, kept encrypted. The password never is. */
@Serializable
data class SeerrAccount(val address: String, val serverName: String, val userId: Int, val userName: String, val credential: SeerrCredential)

/** The person's Seerr, and what the Requests page last showed, so that it opens on it. */
class RequestCenter(private val vault: Vault, private val http: ServiceHttp, private val scope: CoroutineScope, private val mdbList: () -> MdbList?, /** Another device uses the same sign-in. */ private val isShared: () -> Boolean = { false }, /** Whose account; null for the first person. */ who: String? = null, private val now: () -> Long = System::currentTimeMillis) {
    enum class Method { MEDIA_SERVER, SEERR, KEY }
    class Requested(val request: SeerrRequest, val title: SeerrTitle)
    data class Feed(
        val requested: List<Requested> = emptyList(), val rows: List<Pair<SeerrClient.Shelf, List<SeerrTitle>>> = emptyList(), val hasLoaded: Boolean = false,
        /** Why nothing could be shown; null once any part of the page loaded. */
        val error: ServiceError? = null,
    )

    private val saved = Viewer.key(SAVED, who)
    private val _account = MutableStateFlow(vault.read(saved)?.let { runCatching { ServiceJson.decodeFromString<SeerrAccount>(it) }.getOrNull() })
    val account = _account.asStateFlow()
    private val _feed = MutableStateFlow(Feed())
    val feed = _feed.asStateFlow()
    private val _ideas = MutableStateFlow<List<Pair<IdeaList, List<SeerrTitle>>>>(emptyList())
    /** MDBList's lists, as shelves of titles to ask for. */
    val ideas = _ideas.asStateFlow()
    private var ideasOf: Pair<MdbList, Long>? = null
    private val _revision = MutableStateFlow(0)
    /** Moves when a request is made or taken back, so that pages showing its state ask again. */
    val revision = _revision.asStateFlow()
    private val known = HashMap<TitleKey, SeerrTitle>()

    val client: SeerrClient? get() = account.value?.let { SeerrClient(it.address, it.credential, http) }
    private fun signedIn() = client ?: throw SeerrError(SeerrError.Reason.SIGNED_OUT)

    /** [name] is a user name, an email or nothing, and [secret] a password or the key, as [method] says. */
    suspend fun signIn(typed: String, method: Method, name: String, secret: String) {
        val (server, address) = SeerrClient(SeerrClient.address(typed) ?: throw SeerrError(SeerrError.Reason.NOT_SEERR), null, http).info()
        val client = SeerrClient(address, null, http)
        val (user, credential) = when (method) {
            Method.MEDIA_SERVER -> client.signIn(name.trim(), secret)
            Method.SEERR -> client.signInWithEmail(name.trim(), secret)
            Method.KEY -> SeerrCredential(secret.trim(), isKey = true).let { key ->
                val user = try { SeerrClient(address, key, http).me() } catch (e: SeerrError) { throw if (e.reason == SeerrError.Reason.SIGNED_OUT) SeerrError(SeerrError.Reason.WRONG_ACCOUNT) else e }
                user to key
            }
        }
        keep(SeerrAccount(address, server, user.id, user.displayName ?: name.trim(), credential))
    }
    fun signOut() {
        val leaving = client
        val isKey = account.value?.credential?.isKey == true
        keep(null)
        // A key is the server's own: it stays valid.
        if (!isKey && !isShared()) scope.launch { runCatching { leaving?.signOut() } }
    }
    private fun keep(account: SeerrAccount?) {
        vault.write(saved, account?.let { ServiceJson.encodeToString(it) })
        known.clear(); _feed.value = Feed(); _account.value = account; _revision.update { it + 1 }
    }

    /** What is on screen stays until the new answers arrive. */
    suspend fun load() = coroutineScope {
        val account = account.value ?: return@coroutineScope
        val client = signedIn()
        launch { loadIdeas() }
        val lists = SeerrClient.Shelf.entries.map { shelf -> async { shelf to try { client.shelf(shelf) } catch (_: ServiceError) { emptyList() } } }
        val mine = async { try { Result.success(requested(client, account.userId)) } catch (e: ServiceError) { Result.failure(e) } }
        val rows = lists.awaitAll().filter { it.second.isNotEmpty() }
        rows.forEach { (_, titles) -> titles.forEach { known[it.key] = it } }
        val error = mine.await().exceptionOrNull() as? ServiceError
        if (this@RequestCenter.account.value != account) return@coroutineScope
        _feed.update { old ->
            Feed(mine.getCompleted().getOrDefault(old.requested), rows.ifEmpty { old.rows }, hasLoaded = true, error = error.takeIf { rows.isEmpty() || (it as? SeerrError)?.reason == SeerrError.Reason.SIGNED_OUT })
        }
    }
    /** Each request with its title, which Seerr only sends by number. One whose title can't be read is left out. */
    private suspend fun requested(client: SeerrClient, user: Int): List<Requested> = coroutineScope {
        val requests = client.requests(user)
        val titles = requests.map { it.key }.distinct().map { key -> async { key to try { client.title(key) } catch (_: ServiceError) { null } } }.awaitAll().toMap()
        requests.mapNotNull { request -> titles[request.key]?.let { Requested(request, it) } }
    }
    /** Kept for hours: a free MDBList key has a daily allowance. */
    private suspend fun loadIdeas() = coroutineScope {
        val source = mdbList() ?: run { _ideas.value = emptyList(); ideasOf = null; return@coroutineScope }
        ideasOf?.let { (of, at) -> if (of == source && now() - at < IDEAS_LAST) return@coroutineScope }
        try {
            // A list that fails is left out; the others still show.
            val rows = (source.lists().take(OWN_LISTS) + IdeaList.official).map { list -> async { list to try { source.ideas(list) } catch (_: ServiceError) { emptyList() } } }.awaitAll()
                .map { (list, ideas) -> list to ideas.map { SeerrTitle(TitleKey(it.isFilm, it.tmdb), it.name, it.year?.toString()) } }.filter { it.second.isNotEmpty() }
            _ideas.value = rows
            if (rows.isNotEmpty()) ideasOf = source to now()
        } catch (_: ServiceError) {}
    }

    /** The whole title. A card known by its name alone gets its picture from here, once. */
    suspend fun title(key: TitleKey, fresh: Boolean = false): SeerrTitle = known[key]?.takeIf { !fresh } ?: signedIn().title(key).also { known[key] = it }
    suspend fun request(key: TitleKey, seasons: List<Int> = emptyList()) { signedIn().request(key, seasons); changed(key) }
    suspend fun cancel(request: SeerrRequest) { signedIn().cancel(request.id); changed(request.key) }
    private suspend fun changed(key: TitleKey) {
        known.remove(key); _revision.update { it + 1 }
        val account = account.value ?: return
        try { val mine = requested(signedIn(), account.userId); _feed.update { it.copy(requested = mine) } } catch (_: ServiceError) {}
    }

    companion object {
        private const val SAVED = "seerr"
        private const val IDEAS_LAST = 6 * 3_600_000L
        private const val OWN_LISTS = 10

        /** The copy the person's server already has. Asked of the server's own titles: Seerr can say Available for another server. */
        fun copy(title: SeerrTitle, entries: List<CatalogEntry>): Title? {
            val kind = if (title.key.isFilm) Kind.MOVIE else Kind.SERIES
            val name = SearchRank.normalized(title.name)
            return (entries.firstOrNull { it.title.kind == kind && it.ids.tmdb == title.key.tmdb }
                ?: entries.firstOrNull { it.title.kind == kind && it.ids.tmdb == null && title.year != null && it.title.year?.toString() == title.year && SearchRank.normalized(it.title.name) == name })?.title
        }
    }
}
