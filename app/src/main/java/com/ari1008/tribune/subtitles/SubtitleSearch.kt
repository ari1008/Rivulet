// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.subtitles

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** One title's search: what every service has, in one list, and the one being fetched. */
class SubtitleSearch(
    private val scope: CoroutineScope, first: List<String>,
    private val sources: () -> List<SubtitleSource>,
    private val query: suspend (List<String>) -> SubtitleQuery?,
    /** Keeps the file and turns it on. */
    private val install: suspend (SubtitleFile, OnlineSubtitle, String) -> Unit,
    private val limitMs: Long = 15_000,
) {
    var isSearching by mutableStateOf(false); private set
    var isDone by mutableStateOf(false); private set
    var results by mutableStateOf<List<RankedSubtitle>>(emptyList()); private set
    /** The services that failed, without holding back the others. */
    var problems by mutableStateOf<Map<SubtitleService, SubtitleError>>(emptyMap()); private set
    var hasSources by mutableStateOf(true); private set
    /** The preferred one first. */
    var languages by mutableStateOf(first); private set
    /** The row being fetched. */
    var fetching by mutableStateOf<String?>(null); private set
    /** The last one turned on. */
    var last by mutableStateOf<String?>(null); private set
    /** Why the last pick failed. */
    var failure by mutableStateOf<SubtitleError?>(null); private set
    var nothingLeft by mutableStateOf(false); private set
    private var known: SubtitleQuery? = null
    private var asked: Set<SubtitleService> = emptySet()
    /** Given to the person already, or impossible to open: "next" moves past them. */
    private val tried = HashSet<String>()
    private var search: Job? = null
    private var pick: Job? = null

    /** Searches unless it was done already with the same accounts. */
    fun start() {
        if (isSearching || isDone && usable().map { it.service }.toSet() == asked) return
        again()
    }

    fun again() { search?.cancel(); search = scope.launch { run() } }

    fun change(language: String) {
        if (language == languages.first()) return
        languages = (listOf(language) + languages.filter { it != language }.takeLast(1))
        nothingLeft = false; failure = null
        again()
    }

    private fun usable() = sources().filter { it.service != SubtitleService.SUBVAULT || known?.title?.let { t -> t.episode != null } ?: true }

    private suspend fun run() {
        isSearching = true; isDone = false; problems = emptyMap()
        try {
            known = known?.copy(languages = languages) ?: query(languages)
            val asking = known
            val sources = usable()
            asked = sources.map { it.service }.toSet()
            hasSources = sources.isNotEmpty() && asking != null
            if (asking == null || sources.isEmpty()) { results = emptyList(); isDone = true; return }
            val answers = coroutineScope { sources.map { source -> async { source.service to ask(source, asking) } }.awaitAll() }
            problems = answers.mapNotNull { (service, answer) -> (answer.exceptionOrNull() as? SubtitleError)?.let { service to it } }.toMap()
            results = SubtitleRanking.rank(answers.flatMap { it.second.getOrDefault(emptyList()) }, asking)
            isDone = true
        } finally { if (currentCoroutineContext().isActive) isSearching = false }
    }

    private suspend fun ask(source: SubtitleSource, query: SubtitleQuery): Result<List<OnlineSubtitle>> = try {
        withTimeoutOrNull(limitMs) { source.search(query) }?.let { Result.success(it) } ?: Result.failure(SubtitleError.Unreachable())
    } catch (e: CancellationException) { throw e } catch (e: Exception) { Result.failure(e as? SubtitleError ?: SubtitleError.Unreachable()) }

    fun take(item: RankedSubtitle) = pick { fetch(item) }

    /** The best one, then the next best each time. */
    fun takeNext() = pick {
        // A few in a row can be broken; more than that is the services' trouble, not the files'.
        repeat(4) {
            val next = SubtitleRanking.best(results, languages.first(), tried) ?: run { nothingLeft = failure == null; return@pick }
            fetch(next)
            if (failure == null) return@pick
        }
    }

    private fun pick(what: suspend () -> Unit) {
        pick?.cancel()
        failure = null; nothingLeft = false
        pick = scope.launch { try { what() } finally { if (isActive) fetching = null } }
    }

    /** From another service when its own refuses. */
    private suspend fun fetch(item: RankedSubtitle) {
        fetching = item.id; failure = null
        var refused: SubtitleError = SubtitleError.Unreadable()
        val sources = sources()
        for (copy in item.copies) {
            val source = sources.firstOrNull { it.service == copy.service } ?: continue
            try {
                val file = SubtitleFile.read(listOf(SubtitleFile.Raw(item.release.orEmpty(), source.download(copy))), copy.language, known)
                install(file, copy, item.release ?: copy.service.title)
                tried += item.id
                last = item.id
                return
            } catch (e: CancellationException) { throw e } catch (e: Exception) { refused = e as? SubtitleError ?: SubtitleError.Unreadable() }
        }
        tried += item.id
        failure = refused
    }
}
