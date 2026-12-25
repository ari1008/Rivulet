// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.tracking

import com.ari1008.tribune.catalog.writeWhole
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceJson
import java.io.File
import java.time.Instant
import java.time.ZoneId
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

/** What the person said of a title: half stars, 1 to 10, and a like. */
@Serializable data class Opinion(val score: Int? = null, val liked: Boolean = false) { val isEmpty get() = score == null && !liked }
@Serializable data class WatchedFilm(val title: Tracked, val at: Long)

/** Where the tokens live: the encrypted store, or memory in the tests. */
interface TokenStore { fun read(service: TrackingService): String?; fun write(service: TrackingService, text: String?) }

/**
 * The connected accounts, and the one way anything reaches them. What a service could not take is kept and sent again
 * later, but for starts and pauses, which are old news by then. Everything here happens on one thread, that of [scope].
 */
class TrackingHub(private val file: File, private val secrets: TokenStore, private val http: ServiceHttp, private val scope: CoroutineScope, private val now: () -> Long = System::currentTimeMillis, private val base: String? = null) {
    @Serializable data class Pending(val service: TrackingService, val event: TrackingEvent, val title: Tracked)
    @Serializable
    data class State(
        /** The client ID each service is connected with. */
        val clients: Map<TrackingService, String> = emptyMap(),
        /** By [Tracked.key]. Kept here too: no service is asked before showing it. */
        val opinions: Map<String, Opinion> = emptyMap(),
        val pending: List<Pending> = emptyList(),
        /** Films finished in the app, for the Letterboxd file. */
        val watched: List<WatchedFilm> = emptyList(),
        /** Services whose sign-in ran out. */
        val expired: Set<TrackingService> = emptySet(),
        /** Null until the person chooses. */
        val asks: Boolean? = null,
    ) {
        fun opinion(title: Tracked) = opinions[title.key] ?: Opinion()
        /** Whether finishing a title asks for stars: only once there is somewhere to send them, unless chosen. */
        val asksForRating get() = asks ?: clients.isNotEmpty()
    }

    private val _state = MutableStateFlow(runCatching { ServiceJson.decodeFromString<State>(file.readText()) }.getOrDefault(State()))
    val state = _state.asStateFlow()
    /** The title to ask about once the player has closed. */
    val toRate = MutableStateFlow<Tracked?>(null)
    private val refreshing = Mutex()
    /** One at a time for each service: a stop must not overtake its start. */
    private val tails = HashMap<TrackingService, Job>()

    private fun change(with: (State) -> State) {
        _state.update(with)
        runCatching { writeWhole(file) { it.write(ServiceJson.encodeToString(_state.value).toByteArray()) } }
    }
    fun client(service: TrackingService, id: String) = TrackingClient(service, id, http, now, base)

    fun connect(service: TrackingService, clientId: String, tokens: TrackingTokens) {
        secrets.write(service, ServiceJson.encodeToString(tokens))
        change { it.copy(clients = it.clients + (service to clientId), expired = it.expired - service) }
        retryPending()
    }
    fun disconnect(service: TrackingService) {
        val client = state.value.clients[service]?.let { client(service, it) }
        val tokens = tokens(service)
        secrets.write(service, null)
        change { s -> s.copy(clients = s.clients - service, expired = s.expired - service, pending = s.pending.filter { it.service != service }) }
        if (client != null && tokens != null) scope.launch { runCatching { client.revoke(tokens) } }
    }
    /** For a person who leaves: signs out everywhere, and forgets what was kept. */
    fun forget() { TrackingService.entries.forEach(::disconnect); file.delete() }

    /** Kept here, then what changed goes to every connected service. */
    fun setOpinion(opinion: Opinion, of: Tracked) {
        val title = of.whole
        val old = state.value.opinion(title)
        if (opinion == old) return
        change { it.copy(opinions = if (opinion.isEmpty) it.opinions - title.key else it.opinions + (title.key to opinion)) }
        if (opinion.score != old.score) send(opinion.score?.let { TrackingEvent.Rated(it) } ?: TrackingEvent.Unrated, title)
        if (opinion.liked != old.liked) send(TrackingEvent.Liked(opinion.liked), title)
    }
    fun ask(forRating: Boolean) = change { it.copy(asks = forRating) }
    /** A film, or a series with no episode after this one, was finished. */
    fun finished(title: Tracked) { if (state.value.asksForRating && state.value.opinion(title.whole).isEmpty) toRate.value = title.whole }
    fun noteWatched(title: Tracked) {
        if (!title.isFilm) return
        // Its credits again are not a second viewing.
        if (state.value.watched.lastOrNull { it.title == title }?.let { now() - it.at < 3 * 3_600_000 } == true) return
        change { it.copy(watched = it.watched + WatchedFilm(title, now())) }
    }

    fun send(event: TrackingEvent, title: Tracked) {
        for (service in state.value.clients.keys) if (event !is TrackingEvent.Liked || service.hasLikes) enqueue(Pending(service, event, title))
    }
    /** Sends what an earlier attempt could not. */
    fun retryPending() {
        val waiting = state.value.pending
        if (waiting.isEmpty()) return
        change { it.copy(pending = emptyList()) }
        waiting.forEach(::enqueue)
    }
    /** Returns once everything asked for so far has been tried. */
    suspend fun flush() { tails.values.toList().forEach { it.join() } }

    private fun enqueue(item: Pending) {
        val previous = tails[item.service]
        tails[item.service] = scope.launch { previous?.join(); deliver(item) }
    }
    private suspend fun deliver(item: Pending) {
        val client = client(item.service, state.value.clients[item.service] ?: return)
        try {
            try { client.send(item.event, item.title, token(client)) } catch (e: TrackingError) {
                if (e.reason != TrackingError.Reason.SIGNED_OUT) throw e
                client.send(item.event, item.title, token(client, renewing = true))
            }
        } catch (e: ServiceError) {
            if ((e as? TrackingError)?.reason == TrackingError.Reason.SIGNED_OUT && item.service in state.value.clients) change { it.copy(expired = it.expired + item.service) }
            if (e is ServiceError.Unreachable || e is ServiceError.Certificate || (e as? TrackingError)?.isTemporary == true) keep(item)
        }
    }
    private fun keep(item: Pending) {
        val event = when (val event = item.event) {
            is TrackingEvent.Started, is TrackingEvent.Paused -> return
            // Later there is no playback to stop, only something that was watched.
            is TrackingEvent.Stopped -> if (event.percent < SEEN) return else TrackingEvent.Watched(now())
            else -> event
        }
        if (item.service in state.value.clients) change { it.copy(pending = (it.pending + item.copy(event = event)).takeLast(500)) }
    }
    private fun tokens(service: TrackingService) = secrets.read(service)?.let { runCatching { ServiceJson.decodeFromString<TrackingTokens>(it) }.getOrNull() }
    private suspend fun token(client: TrackingClient, renewing: Boolean = false): String = refreshing.withLock {
        val signedOut = { TrackingError(TrackingError.Reason.SIGNED_OUT) }
        val tokens = tokens(client.service) ?: throw signedOut()
        if (!renewing && !tokens.needsRefresh(now())) return tokens.access
        // A refresh token works once, so nobody else may use it meanwhile.
        val fresh = client.refresh(tokens)
        if (client.service !in state.value.clients) throw signedOut()
        secrets.write(client.service, ServiceJson.encodeToString(fresh))
        fresh.access
    }

    companion object {
        const val SEEN = 80.0

        /** The file letterboxd.com/import reads. Letterboxd gives personal apps no other way in. */
        fun letterboxd(state: State, zone: ZoneId = ZoneId.systemDefault()): String {
            val seen = HashSet<String>()
            fun quoted(field: String) = if (field.any { it in ",\"\n\r" }) "\"${field.replace("\"", "\"\"")}\"" else field
            val rows = state.watched.sortedBy { it.at }.map { (title, at) ->
                val stars = state.opinion(title).score?.let { if (it % 2 == 0) "${it / 2}" else "${it / 2}.5" }
                listOf(title.ids.tmdb, title.ids.imdb, title.name, title.year, Instant.ofEpochMilli(at).atZone(zone).toLocalDate(), stars, !seen.add(title.key)).joinToString(",") { quoted(it?.toString().orEmpty()) }
            }
            return (listOf("tmdbID,imdbID,Title,Year,WatchedDate,Rating,Rewatch") + rows).joinToString("\n", postfix = "\n")
        }
    }
}

/**
 * Turns what a player does into one event for each thing the person did. The services ask for exactly that: a report every
 * ten seconds would get the app blocked.
 */
class Scrobbler<T : Any>(private val hub: TrackingHub, private val scope: CoroutineScope, /** Null for what no service should hear of. */ private val identify: suspend (T) -> Tracked?, private val hasNext: suspend (T) -> Boolean) {
    private var item: T? = null
    private var name: CompletableDeferred<Tracked?>? = null
    private var last: Boolean? = null
    /** In the order they happened, though the first waits for the title's numbers. */
    private var tail: Job? = null

    /** [isPlaying] is what the person wants: waiting for data is not something they did. */
    fun report(of: T, isPlaying: Boolean, atMs: Long, durationMs: Long) {
        if (durationMs <= 0) return
        if (item != of) { stop(atMs, durationMs); item = of }
        // Nothing pauses before it starts.
        if (last == isPlaying || last == null && !isPlaying) return
        last = isPlaying
        val percent = percent(atMs, durationMs)
        if (hub.state.value.clients.isNotEmpty()) after(of) { hub.send(if (isPlaying) TrackingEvent.Started(percent) else TrackingEvent.Paused(percent), it) }
    }

    fun stop(atMs: Long, durationMs: Long) {
        val of = item ?: return
        val wasPlayed = last != null
        if (wasPlayed) {
            val percent = percent(atMs, durationMs)
            if (percent >= TrackingHub.SEEN || hub.state.value.clients.isNotEmpty()) after(of) { title ->
                hub.send(TrackingEvent.Stopped(percent), title)
                if (percent >= TrackingHub.SEEN) hub.noteWatched(title)
                if (percent >= OVER && hub.state.value.asksForRating && (title.isFilm || !hasNext(of))) hub.finished(title)
            }
        }
        item = null; last = null; name = null
    }
    suspend fun flush() { tail?.join() }

    private fun after(of: T, then: suspend (Tracked) -> Unit) {
        val previous = tail
        val known = name ?: CompletableDeferred<Tracked?>().also { found -> name = found; scope.launch { found.complete(runCatching { identify(of) }.getOrNull()) } }
        tail = scope.launch { previous?.join(); known.await()?.let { then(it) } }
    }
    private fun percent(at: Long, of: Long) = if (of <= 0) 0.0 else (at * 100.0 / of).coerceIn(0.0, 100.0)

    private companion object { /** The credits are rolling. */ const val OVER = 90.0 }
}
