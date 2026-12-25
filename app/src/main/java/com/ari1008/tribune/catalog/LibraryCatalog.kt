// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Title
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The films and series of the servers, kept on the device so that a search answers as fast as it is typed and the
 * collections need no server. Read from disk at launch, then brought up to date.
 */
class LibraryCatalog(
    private val files: CatalogFiles, val guide: StreamingGuide?, private val awards: () -> FilmAwards, private val scope: CoroutineScope,
    private val now: () -> Long = System::currentTimeMillis, private val retryDelay: Long = 2_000, private val saveEvery: Long = 20_000,
) {
    data class State(
        /** Moves when the titles change. */
        val titles: Int = 0,
        /** Moves when a search would answer otherwise. */
        val search: Int = 0,
        val isReading: Boolean = false,
        /** How far the first reading of a library is. */
        val progress: Progress? = null,
        /** The server did not give everything. The next reading asks for the rest. */
        val isUnfinished: Boolean = false,
    )
    data class Progress(val library: String, val read: Int, val total: Int)

    /** [parts] by the owner of each server's libraries. */
    private class Shown(val parts: Map<String, CatalogSnapshot>, var entries: List<CatalogEntry>, val index: CatalogIndex?)

    private val _state = MutableStateFlow(State())
    val state = _state.asStateFlow()
    private var source: CatalogSource? = null
    private var shown: Shown? = null
    private var checkedAt = 0L
    private var reading: Job? = null
    private var collections: Pair<Int, Deferred<SmartCollections>>? = null

    /** The server to read from now on; null once signed out. */
    fun follow(next: CatalogSource?) {
        if (next?.owner == source?.owner) { source = next; return }
        reading?.cancel(); reading = null
        source = next; shown = null; checkedAt = 0
        _state.update { State(it.titles + 1, it.search + 1) }
        refresh()
    }

    /** Reads what is new, unless that was done a moment ago. */
    fun refresh(force: Boolean = false) {
        val from = source ?: return
        if (reading?.isActive == true || !force && now() - checkedAt < CHECK_EVERY) return
        _state.update { it.copy(isReading = true) }
        reading = scope.launch {
            try { read(from) } finally { if (source === from) _state.update { it.copy(isReading = false, progress = null) } }
        }
    }
    suspend fun waitForReading() { reading?.join() }

    /** What the device knows of [query]; nothing until its first page has landed. */
    suspend fun search(query: String): SearchHits {
        val now = shown ?: return SearchHits()
        return withContext(Dispatchers.Default) { now.index?.search(query, now.entries) ?: SearchHits() }
    }

    /** Null until something was read. */
    suspend fun collections(): SmartCollections? {
        val entries = shown?.entries ?: return null
        val revision = state.value.titles
        collections?.let { (at, answer) -> if (at == revision) return answer.await() }
        val answer = scope.async {
            val streaming = guide?.platforms().orEmpty()
            withContext(Dispatchers.Default) { SmartCollections(entries, streaming, awards()) }
        }
        collections = revision to answer
        return answer.await()
    }
    val entries: List<CatalogEntry> get() = shown?.entries.orEmpty()
    /** The films and series someone is credited on, by their name: each server has its own number for them. */
    suspend fun withPerson(name: String): List<Title> = withContext(Dispatchers.Default) { entries.filter { e -> e.credits.any { it.person.name == name } }.sortedByDescending { it.title.year ?: 0 }.map { it.title } }

    /** Where the titles stream, newest first. Only the pages that show it need it, so they ask. */
    fun updateStreaming() {
        val entries = shown?.entries ?: return
        guide?.update(entries.sortedByDescending { it.title.year ?: 0 }) { changed() }
    }
    /** The TMDB key came or went. */
    fun keyChanged() { changed(); updateStreaming() }
    private fun changed() = _state.update { it.copy(titles = it.titles + 1) }

    /** Takes the watched and favorite marks of a title just read from the server. The file is left as it is until the next reading. */
    fun replace(title: Title) {
        val now = shown ?: return
        val place = now.entries.indexOfFirst { it.title.id == title.id }
        val old = now.entries.getOrNull(place) ?: return
        if (old.title.played == title.played && old.title.favorite == title.favorite && old.title.positionMs == title.positionMs) return
        now.entries = now.entries.toMutableList().also { it[place] = old.copy(title = old.title.copy(played = title.played, favorite = title.favorite, positionMs = title.positionMs)) }
        _state.update { it.copy(titles = it.titles + 1, search = it.search + 1) }
    }

    private suspend fun read(from: CatalogSource) {
        if (shown == null) withContext(Dispatchers.IO) { from.parts.mapNotNull { part -> files.load(part.owner)?.let { part.owner to it } }.toMap() }.let { if (it.isNotEmpty()) show(it) }
        // One that is off keeps what the device knows of it.
        val hasFailed = from.parts.map { readPart(it) }.any { !it }
        if (!hasFailed) checkedAt = now()
        _state.update { it.copy(progress = null, isUnfinished = hasFailed) }
        withContext(Dispatchers.IO) { files.removeOld() }
    }

    /** False when the server did not give everything. */
    private suspend fun readPart(from: CatalogSource): Boolean {
        val libraries = try { from.libraries() } catch (e: CancellationException) { throw e } catch (_: Exception) { return false }
        if (libraries.isEmpty()) return true
        val known = shown?.parts?.get(from.owner)
        val old = known?.libraries.orEmpty().associateBy { it.id }
        val fresh = ArrayList<CatalogSnapshot.Shelf>()
        var hasChanged = old.keys != libraries.mapTo(HashSet()) { it.id }
        var hasFailed = false
        var savedAt = now()
        libraries.forEachIndexed { i, library ->
            val stored = old[library.id]
            if (stored?.isWhole == true) try {
                if (isCurrent(stored, library, from)) { fresh += stored; return@forEachIndexed }
            } catch (e: CancellationException) { throw e } catch (_: Exception) { hasFailed = true; fresh += stored; return@forEachIndexed }
            // The first reading of a large library takes a while: it can be searched, and is kept, as it lands.
            val isFirst = stored?.isWhole != true
            val result = download(library, from, stored?.takeIf { isFirst }, if (hasFailed) 1 else ATTEMPTS) { part ->
                if (!isFirst) return@download
                _state.update { it.copy(progress = Progress(library.name, part.entries.size, part.total)) }
                if (shown?.parts?.containsKey(from.owner) == true && now() - savedAt < saveEvery) return@download
                keep(CatalogSnapshot(fresh + part + libraries.drop(i + 1).mapNotNull { old[it.id] }), from)
                savedAt = now()
            }
            if (!result.isWhole) hasFailed = true
            if (result.isWhole || isFirst) { fresh += result; hasChanged = true } else fresh += stored!!
        }
        if (hasChanged && fresh.any { it.isWhole || it.entries.isNotEmpty() }) keep(CatalogSnapshot(fresh), from)
        _state.update { it.copy(progress = null) }
        return !hasFailed
    }

    /** Titles get edited and watched: past some hours a library is read again even when it counts as many. */
    private suspend fun isCurrent(stored: CatalogSnapshot.Shelf, library: Library, from: CatalogSource) =
        now() - stored.fetchedAt < MAX_AGE && from.entries(library, 0, 1).total == stored.total

    /** Every title of the library, a page at a time, from where [stored] stopped. What it has so far when the server gives up. */
    private suspend fun download(library: Library, from: CatalogSource, stored: CatalogSnapshot.Shelf?, attempts: Int, onPage: suspend (CatalogSnapshot.Shelf) -> Unit): CatalogSnapshot.Shelf {
        val entries = ArrayList(stored?.entries.orEmpty())
        val seen = entries.mapTo(HashSet()) { it.title.id }
        val pool = CreditPool()
        val startedAt = stored?.fetchedAt ?: now()
        var next: Int? = stored?.next ?: 0
        var total = stored?.total ?: 0
        var limit = PAGE
        var failures = 0
        while (true) {
            val start = next ?: break
            val page = try { from.entries(library, start, limit) } catch (e: CancellationException) { throw e } catch (_: Exception) {
                if (++failures >= attempts) break
                limit = maxOf(limit / 3, 30)
                delay(retryDelay)
                continue
            }
            failures = 0
            withContext(Dispatchers.Default) { page.entries.filter { (it.title.kind == Kind.MOVIE || it.title.kind == Kind.SERIES) && seen.add(it.title.id) }.mapTo(entries, pool::share) }
            total = page.total
            // An empty page means that the server counted too many.
            next = (start + page.read).takeIf { page.read > 0 && it < page.total }
            onPage(CatalogSnapshot.Shelf(library.id, startedAt, next, total, ArrayList(entries)))
        }
        return CatalogSnapshot.Shelf(library.id, startedAt, next, total, entries)
    }

    private suspend fun keep(snapshot: CatalogSnapshot, from: CatalogSource) {
        show(shown?.parts.orEmpty() + (from.owner to snapshot))
        withContext(Dispatchers.IO) { runCatching { files.save(snapshot, from.owner) } }
    }

    private suspend fun show(parts: Map<String, CatalogSnapshot>) {
        val entries = withContext(Dispatchers.Default) { parts.values.flatMap { it.entries } }
        // The collections need no index, which takes longer than all the rest.
        if (shown == null) { shown = Shown(parts, entries, null); changed() }
        val index = withContext(Dispatchers.Default) { CatalogIndex(entries) }
        currentCoroutineContextActive()
        shown = Shown(parts, entries, index)
        _state.update { it.copy(titles = it.titles + 1, search = it.search + 1) }
    }
    private suspend fun currentCoroutineContextActive() = kotlin.coroutines.coroutineContext.ensureActive()

    private companion object {
        const val CHECK_EVERY = 15 * 60_000L
        const val MAX_AGE = 6 * 3_600_000L
        const val PAGE = 300
        const val ATTEMPTS = 3
    }
}
