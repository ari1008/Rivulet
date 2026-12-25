// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import android.util.LruCache
import com.ari1008.tribune.catalog.CatalogPage
import com.ari1008.tribune.downloads.Conversion
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The servers someone signed in to, as one. A question about a title goes to the server that has it; the others are put
 * to all, and one that is switched off takes nothing from the rest. [servers] must carry tags, but for one at most.
 */
class AllServers(private val servers: List<MediaServer>, private val scope: CoroutineScope, private val patience: Long = 8_000, private val shortPatience: Long = 1_500, private val now: () -> Long = System::currentTimeMillis) : MediaServer {
    override val parts: List<MediaServer> get() = servers
    override fun of(id: String): MediaServer =
        servers.firstOrNull { it is TaggedServer && it.tag.isOn(id) } ?: servers.firstOrNull { it !is TaggedServer } ?: servers.first()

    override val account get() = servers.first().account
    override val owner = servers.joinToString("+") { it.owner }
    override val remembered = LruCache<String, Any>(60 * servers.size)

    private val _changes = MutableStateFlow(0)
    override val changes: StateFlow<Int> = _changes.asStateFlow()
    override fun changed() = _changes.update { it + 1 }
    init { for (server in servers) scope.launch { var last = server.changes.value; server.changes.collect { if (it != last) { last = it; changed() } } } }

    // Asking all of them

    private val _silent = MutableStateFlow<List<String>>(emptyList())
    override val silent: StateFlow<List<String>> = _silent.asStateFlow()
    private val quiet = HashSet<MediaServer>()
    private val told = HashMap<MediaServer, Long>()

    @Synchronized private fun isQuiet(server: MediaServer) = server in quiet
    @Synchronized private fun heard(server: MediaServer, isThere: Boolean) {
        if (if (isThere) quiet.remove(server) else quiet.add(server)) _silent.value = servers.filter { it in quiet }.map(::label)
    }
    /** It answered after the others were shown: the pages ask again, but not in circles for one that is always late. */
    private fun cameLate(server: MediaServer) {
        heard(server, true)
        val isNew = synchronized(this) { val at = now(); if (at - (told[server] ?: -LATE_EVERY_MS) < LATE_EVERY_MS) false else { told[server] = at; true } }
        if (isNew) changed()
    }

    /** What each says, in order, without those that failed or take too long. An error only when none answered. */
    private suspend fun <T> each(ask: suspend (MediaServer) -> T): List<Pair<MediaServer, T>> {
        val started = now()
        val asked: List<Pair<MediaServer, Deferred<Result<T>>>> = servers.map { it to scope.async { runCatching { ask(it) } } }
        try {
            val (slow, usual) = asked.partition { isQuiet(it.first) }
            withTimeoutOrNull(patience) { usual.map { it.second }.awaitAll() }
            // One that was off a moment ago most likely still is.
            withTimeoutOrNull((shortPatience - (now() - started)).coerceAtLeast(1)) { slow.map { it.second }.awaitAll() }
            while (true) {
                val waited = asked.map { it.second }.filter { !it.isCompleted }
                if (waited.isEmpty() || asked.any { (_, answer) -> answer.isCompleted && answer.await().isSuccess }) break
                select { waited.forEach { answer -> answer.onAwait { } } }
            }
        } catch (e: CancellationException) { asked.forEach { it.second.cancel() }; throw e }

        val answers = asked.mapNotNull { (server, answer) ->
            if (!answer.isCompleted) {
                heard(server, false)
                scope.launch { if (answer.await().isSuccess) cameLate(server) }
                null
            } else server to answer.await()
        }
        // Refusing one question is not being switched off.
        for ((server, answer) in answers) heard(server, answer.exceptionOrNull() !is ServerError.Unreachable)
        if (answers.none { it.second.isSuccess }) throw answers.firstNotNullOfOrNull { it.second.exceptionOrNull() } ?: ServerError.Unreachable()
        return answers.mapNotNull { (server, answer) -> answer.getOrNull()?.let { server to it } }
    }
    private suspend fun <T> all(ask: suspend (MediaServer) -> List<T>): List<T> = each(ask).flatMap { it.second }

    // Names

    override fun label(of: MediaServer): String {
        val name = of.account.serverName
        val twins = servers.filter { it.account.serverName == name }
        return when {
            twins.size < 2 -> name
            twins.count { it.account.kind == of.account.kind } < 2 -> "$name (${of.account.kind.title})"
            else -> "$name (${of.account.userName})"
        }
    }
    private fun Library.from(server: MediaServer) = copy(name = "$name · ${label(server)}")

    // Put together

    override suspend fun libraries() = each { it.libraries() }.flatMap { (server, list) -> list.map { it.from(server) } }
    override suspend fun home(): Home {
        val homes = each { it.home() }
        val resume = homes.map { it.second.resume }
        // In turns: nothing says when each was watched, and the second server's must not all come last.
        val turns = (0 until (resume.maxOfOrNull { it.size } ?: 0)).flatMap { i -> resume.mapNotNull { it.getOrNull(i) } }
        val featured = homes.mapNotNull { it.second.featured }
        return Home(
            featured.getOrNull(((now() / 86_400_000) % featured.size.coerceAtLeast(1)).toInt()), TitleCopies.once(turns),
            homes.flatMap { (server, home) -> home.rows.map { Row(it.library.from(server), it.titles) } }, homes.flatMap { (server, home) -> home.libraries.map { it.from(server) } },
        )
    }
    override suspend fun sagas() = all { it.sagas() }
    override suspend fun liked() = all { it.liked() }.distinctBy { it.imdb }
    override suspend fun search(text: String) = TitleCopies.once(all { it.search(text) })
    override suspend fun favorites() = TitleCopies.once(all { it.favorites() })

    override suspend fun copies(title: Title): List<TitleCopy> {
        val own = of(title.id)
        val ids by lazyIdentity(own, title)
        val others = servers - own
        if (others.isEmpty() || title.kind != Kind.MOVIE && title.kind != Kind.SERIES && title.kind != Kind.EPISODE) return emptyList()
        return each { server ->
            if (server === own) return@each null
            // A server finds a series by its name, not an episode by its number.
            val wanted = if (title.kind == Kind.EPISODE) Title("", Kind.SERIES, title.seriesName ?: return@each null) else title
            val found = server.search(wanted.name).firstOrNull { TitleCopies.isSame(it, wanted) } ?: return@each null
            if (title.kind == Kind.EPISODE) server.episodes(found.id).firstOrNull { title.number != null && it.number == title.number && it.seasonNumber == title.seasonNumber }
            else found.takeUnless { TitleCopies.isOther(ids.await() ?: Ids.NONE, runCatching { server.identity(it) }.getOrNull()?.ids ?: Ids.NONE) }
        }.mapNotNull { (server, copy) -> copy?.let { TitleCopy(label(server), it) } }
    }
    private fun lazyIdentity(own: MediaServer, title: Title) = lazy { scope.async { runCatching { own.identity(title) }.getOrNull()?.ids } }

    // For the one that has it

    override suspend fun entries(library: Library, start: Int, limit: Int): CatalogPage = of(library.id).entries(library, start, limit)
    override suspend fun titles(library: Library, sort: Sort, unwatchedOnly: Boolean, start: Int, limit: Int) = of(library.id).titles(library, sort, unwatchedOnly, start, limit)
    override suspend fun saga(id: String) = of(id).saga(id)
    override suspend fun withPerson(id: String) = of(id).withPerson(id)
    override suspend fun detail(id: String) = of(id).detail(id)
    override suspend fun seasons(seriesId: String) = of(seriesId).seasons(seriesId)
    override suspend fun episodes(seriesId: String, seasonId: String?) = of(seriesId).episodes(seriesId, seasonId)
    override suspend fun nextUp(seriesId: String) = of(seriesId).nextUp(seriesId)
    override suspend fun similar(id: String) = of(id).similar(id)
    override suspend fun setPlayed(id: String, played: Boolean) = of(id).setPlayed(id, played)
    override suspend fun setFavorite(id: String, favorite: Boolean) = of(id).setFavorite(id, favorite)
    override suspend fun identity(title: Title, version: String?) = of(title.id).identity(title, version)
    override suspend fun after(episode: Title) = of(episode.id).after(episode)
    override suspend fun skips(id: String) = of(id).skips(id)
    override suspend fun playback(id: String, ask: (userId: String) -> PlaybackInfoRequest) = of(id).playback(id, ask)
    override fun fileUrl(titleId: String, source: EmbySource, session: String?) = of(titleId).fileUrl(titleId, source, session)
    override fun subtitleUrl(titleId: String, source: EmbySource, index: Int) = of(titleId).subtitleUrl(titleId, source, index)
    override fun file(titleId: String, version: String?) = of(titleId).file(titleId, version)
    override suspend fun report(event: PlaybackEvent, report: PlaybackReport) = of(report.itemId).report(event, report)

    /** These name no title, so nothing says whose they are. */
    private fun ofOne(): Nothing = error("Ask the title's own server: of(id)")
    override fun resolve(serverRelative: String): String = ofOne()
    override suspend fun stopConversion(session: String): Unit = ofOne()
    override suspend fun signOut(): Unit = ofOne()

    override val downloads: ServerDownloads = object : ServerDownloads {
        override suspend fun isAllowed(): Boolean = ofOne()
        override suspend fun plan(id: String) = of(id).downloads.plan(id)
        override suspend fun ready(titleId: String, sourceId: String?) = of(titleId).downloads.ready(titleId, sourceId)
        override fun original(titleId: String, sourceId: String?) = of(titleId).downloads.original(titleId, sourceId)
        override fun subtitle(titleId: String, source: EmbySource, index: Int) = of(titleId).downloads.subtitle(titleId, source, index)
        override suspend fun convert(titleId: String, sourceId: String?, kbps: Int) = of(titleId).downloads.convert(titleId, sourceId, kbps)
        override suspend fun pieces(titleId: String, sourceId: String?, kbps: Int) = of(titleId).downloads.pieces(titleId, sourceId, kbps)
        override suspend fun progress(conversion: Conversion): Int? = ofOne()
        override suspend fun lastSeen(id: String) = of(id).downloads.lastSeen(id)
        override suspend fun tell(id: String, positionMs: Long, isPlayed: Boolean) = of(id).downloads.tell(id, positionMs, isPlayed)
    }

    override val music: MusicSource = object : MusicSource {
        override suspend fun libraries() = each { it.music.libraries() }.flatMap { (server, list) -> list.map { it.from(server) } }
        override suspend fun artists(library: Library, filter: MusicFilter, start: Int, limit: Int) = of(library.id).music.artists(library, filter, start, limit)
        override suspend fun albums(library: Library, filter: MusicFilter, start: Int, limit: Int) = of(library.id).music.albums(library, filter, start, limit)
        override suspend fun songs(library: Library, filter: MusicFilter, start: Int, limit: Int) = of(library.id).music.songs(library, filter, start, limit)
        override suspend fun genres(library: Library) = of(library.id).music.genres(library)
        override suspend fun search(text: String) = each { it.music.search(text) }.map { it.second }.let { all -> MusicHits(all.flatMap { it.artists }, all.flatMap { it.albums }, all.flatMap { it.songs }) }
        override suspend fun artist(id: String) = of(id).music.artist(id)
        override suspend fun album(id: String) = of(id).music.album(id)
        override suspend fun songsOf(artistId: String) = of(artistId).music.songsOf(artistId)
        override suspend fun playlists(library: Library) = of(library.id).music.playlists(library)
        override suspend fun inPlaylist(id: String, start: Int, limit: Int) = of(id).music.inPlaylist(id, start, limit)
        override suspend fun addTo(playlist: String, songs: List<String>) = of(playlist).music.addTo(playlist, songs)
        override suspend fun create(name: String, songs: List<String>) = of(songs.first()).music.create(name, songs)
        override suspend fun lyrics(songId: String) = of(songId).music.lyrics(songId)
        override suspend fun stream(songId: String, formats: SoundFormats, convert: Boolean) = of(songId).music.stream(songId, formats, convert)
    }

    override val photos: PhotoSource = object : PhotoSource {
        /** What all can do; a page about one library asks its own server. */
        override val sorts get() = PhotoSort.entries.filter { sort -> servers.all { sort in it.photos.sorts } }
        override suspend fun libraries() = each { it.photos.libraries() }.flatMap { (server, list) -> list.map { it.from(server) } }
        override suspend fun folders(library: String, folder: String?) = of(library).photos.folders(library, folder)
        override suspend fun photos(library: String, folder: String?, query: PhotoQuery, start: Int, limit: Int) = of(library).photos.photos(library, folder, query, start, limit)
        override suspend fun years(library: String) = of(library).photos.years(library)
        override suspend fun details(photo: Photo) = of(photo.id).photos.details(photo)
    }

    private companion object { const val LATE_EVERY_MS = 60_000L }
}
