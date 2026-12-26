// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.films

import com.ari1008.tribune.people.Viewer
import android.content.Context
import android.util.LruCache
import androidx.core.content.edit
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleDetail
import com.ari1008.tribune.data.TitlePage
import com.ari1008.tribune.data.TitleSource
import com.ari1008.tribune.data.Version
import com.ari1008.tribune.live.LiveError
import com.ari1008.tribune.live.LiveSource
import com.ari1008.tribune.live.LiveTv
import com.ari1008.tribune.live.XtreamReply
import com.ari1008.tribune.locks.AdultFound
import com.ari1008.tribune.locks.AdultLock
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

data class FilmsState(
    /** What can be shown: nothing while the setting is off, or for a list of channels. */
    val films: Int = 0, val series: Int = 0,
    val isReading: Boolean = false, val error: Throwable? = null,
    /** The person's choice in Account. */
    val isOn: Boolean = true,
) {
    val isEmpty get() = films == 0 && series == 0
}

/**
 * The films and series of the subscription, a category of their own beside the server's. The lists are read whole once a
 * day and kept on the device; the details are asked for one title at a time, never in a loop, as panels ban for that.
 */
class IptvFilms(context: Context, private val live: LiveTv, private val adults: AdultLock, private val scope: CoroutineScope,
    /** Who added this subscription for themselves; null for the home's. */ own: String? = null,
    /** Whose watched films: null for the first person. */ private val viewer: () -> String? = { null },
) : TitleSource {
    private val database by lazy { FilmsDatabase(context, "$name.db").also { it.use(viewer()) } }
    private val name = Viewer.key("films", own)
    private val saved = context.getSharedPreferences(name, Context.MODE_PRIVATE)
    private val folder = context.cacheDir
    private val _state = MutableStateFlow(FilmsState(isOn = saved.getBoolean("on", true)))
    val state: StateFlow<FilmsState> = _state.asStateFlow()

    override val remembered = LruCache<String, Any>(60)
    private val _changes = MutableStateFlow(0)
    override val changes: StateFlow<Int> = _changes.asStateFlow()
    private fun changed() = _changes.update { it + 1 }

    private var reading: Job? = null
    private val isOpen get() = adults.shield.value.isOpen
    private val source: LiveSource? get() = live.state.value.source?.takeIf { it.isXtream }

    init {
        // The panel's address is only compared, never kept: a subscription added in place of another starts afresh.
        scope.launch {
            live.state.map { it.opened to it.source?.let(::mark) }.distinctUntilChanged().collect { (opened, mark) ->
                if (opened) follow(mark)
            }
        }
        scope.launch {
            adults.shield.collect { shield ->
                if (!_state.value.isEmpty || shield.isOpen) {
                    withContext(Dispatchers.IO) { runCatching { database.apply(shield) } }
                    // Pages seen while the lock was open must not come back once it is shut.
                    remembered.evictAll()
                    count()
                }
            }
        }
    }

    /** Someone else uses the app. */
    fun reload() { scope.launch { withContext(Dispatchers.IO) { runCatching { database.use(viewer()) } }; details.clear(); remembered.evictAll(); changed() } }
    fun forget(who: String) { scope.launch(Dispatchers.IO) { runCatching { database.forget(who) } } }

    private fun mark(source: LiveSource) = listOf(source.address, source.username, source.isXtream).hashCode()

    private suspend fun follow(mark: Int?) {
        if (mark == null || saved.getInt("source", 0) != mark) {
            reading?.cancel()
            details.clear(); remembered.evictAll()
            val isOn = _state.value.isOn
            withContext(Dispatchers.IO) { runCatching { database.clear() } }
            saved.edit { clear(); putBoolean("on", isOn); if (mark != null) putInt("source", mark) }
            _state.value = FilmsState(isOn = isOn)
            changed()
        } else {
            withContext(Dispatchers.IO) { runCatching { note() } }
            count()
        }
        read()
    }

    private fun note() {
        adults.note(AdultFound.of(database.counts()), name)
        database.apply(adults.shield.value)
    }

    private suspend fun count() {
        val on = _state.value.isOn && source != null
        val (films, series) = withContext(Dispatchers.IO) { runCatching { if (on) database.count(false, isOpen) to database.count(true, isOpen) else 0 to 0 }.getOrDefault(0 to 0) }
        _state.update { it.copy(films = films, series = series) }
        changed()
    }

    fun show(isOn: Boolean) {
        saved.edit { putBoolean("on", isOn) }
        _state.update { it.copy(isOn = isOn) }
        remembered.evictAll()
        scope.launch { count() }
        read()
    }

    /** Reads again what is a day old. A panel that is down is left alone for a while. */
    fun read(force: Boolean = false) {
        val source = source ?: return
        if (!_state.value.isOn || reading?.isActive == true) return
        val now = System.currentTimeMillis()
        if (!force && now - saved.getLong("failed", 0) < RETRY_MS) return
        val old = listOf(false, true).filter { force || now - saved.getLong(readKey(it), 0) > FRESH_MS }
        if (old.isEmpty()) return
        reading = scope.launch {
            _state.update { it.copy(isReading = true, error = null) }
            var failure: Throwable? = null
            for (ofSeries in old) {
                try {
                    list(source, ofSeries)
                    saved.edit { putLong(readKey(ofSeries), System.currentTimeMillis()) }
                    count()
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    failure = e
                }
            }
            saved.edit { if (failure == null) remove("failed") else putLong("failed", System.currentTimeMillis()) }
            _state.update { it.copy(isReading = false, error = failure) }
        }
    }

    private fun readKey(ofSeries: Boolean) = if (ofSeries) "seriesRead" else "filmsRead"

    /** Brought whole to the device first: the network never holds the database, and a list cut short changes nothing. */
    private suspend fun list(source: LiveSource, ofSeries: Boolean) {
        // A list of folders that fails only costs the folders.
        val folders = try { live.ask(source.api(if (ofSeries) "get_series_categories" else "get_vod_categories")?.toString(), XtreamReply::categories) } catch (_: LiveError) { emptyMap() }
        val file = withContext(Dispatchers.IO) { File.createTempFile("list", null, folder) }
        try {
            live.ask(source.api(if (ofSeries) "get_series" else "get_vod_streams")?.toString()) { input -> file.outputStream().use { input.copyTo(it, 1 shl 16) } }
            withContext(Dispatchers.IO) {
                database.replace(ofSeries, folders, { counts -> adults.note(AdultFound.of(counts), name); adults.shield.value }) { add ->
                    file.inputStream().use { PanelReply.titles(it, ofSeries, add) }
                }
            }
        } finally {
            withContext(kotlinx.coroutines.NonCancellable + Dispatchers.IO) { file.delete() }
        }
    }

    // Lists

    suspend fun folders(ofSeries: Boolean): List<FilmFolder> = onDevice { database.folders(ofSeries, adults.shield.value) }
    suspend fun underWay(ofSeries: Boolean): List<Title> = onDevice { database.underWay(ofSeries, isOpen, 24) }

    override suspend fun titles(library: Library, sort: Sort, unwatchedOnly: Boolean, start: Int, limit: Int): TitlePage = onDevice {
        val folder = library.id.substringAfter('/', "").ifEmpty { null }
        database.page(library.kind == Kind.SERIES, folder, sort, unwatchedOnly, isOpen, start, limit)
    }

    override suspend fun search(text: String): List<Title> = if (_state.value.isEmpty) emptyList() else onDevice {
        // The best of both, films first.
        database.search(text, false, isOpen, 40) + database.search(text, true, isOpen, 40)
    }

    override suspend fun favorites(): List<Title> = onDevice { database.favorites(isOpen) }
    /** A panel cannot be asked what someone plays in. */
    override suspend fun withPerson(id: String): List<Title> = emptyList()
    override suspend fun similar(id: String): List<Title> = when (val panelId = PanelId.of(id)) {
        is PanelId.Film -> onDevice { database.similar(false, panelId.id, isOpen, 20) }
        is PanelId.Series -> onDevice { database.similar(true, panelId.id, isOpen, 20) }
        else -> emptyList()
    }

    private suspend fun <T> onDevice(work: () -> T): T = withContext(Dispatchers.IO) { work() }

    // Details

    private class Asked(val at: Long, val answer: Deferred<Any>)
    private val details = HashMap<String, Asked>()

    /** A page and its player ask several times within seconds: they share one request. */
    @Suppress("UNCHECKED_CAST")
    private suspend fun <T : Any> detail(key: String, action: String, id: Pair<String, String>, read: (String) -> T): T = withContext(Dispatchers.Main.immediate) {
        val now = System.currentTimeMillis()
        details.values.removeAll { now - it.at > DETAIL_MS }
        val asked = details.getOrPut(key) {
            Asked(now, scope.async(kotlinx.coroutines.SupervisorJob()) { live.ask((source ?: throw LiveError.NotAList()).api(action, id)?.toString()) { read(it.readBytes().decodeToString()) } })
        }
        try { asked.answer.await() as T } catch (e: Exception) { if (asked.answer.isCompleted) details.remove(key); throw e }
    }

    private suspend fun film(id: String): PanelFilm = detail("m$id", "get_vod_info", "vod_id" to id, PanelReply::film)
    private suspend fun series(id: String): PanelSeries = detail("s$id", "get_series_info", "series_id" to id, PanelReply::series)

    private suspend fun listed(ofSeries: Boolean, id: String): Listed = onDevice { database.listed(ofSeries, id, isOpen) } ?: throw ServerError.NotFound()

    override suspend fun detail(id: String): TitleDetail = when (val panelId = PanelId.of(id)) {
        is PanelId.Film -> {
            val listed = listed(false, panelId.id)
            // The list is enough to play it: a panel with no details still has the film.
            val film = try { film(panelId.id) } catch (_: LiveError) { null }
            val title = listed.title.with(film?.about).let { t -> t.copy(runtimeMs = film?.file?.durationMs?.takeIf { it > 0 } ?: t.runtimeMs) }
            TitleDetail(title, emptyList(), versions(film?.file), film?.about?.cast.orEmpty(), film?.about?.directors.orEmpty())
        }
        is PanelId.Series -> {
            val title = listed(true, panelId.id).title
            val series = series(panelId.id)
            TitleDetail(title.with(series.about).copy(seasonCount = series.seasons.size), emptyList(), emptyList(), series.about.cast, series.about.directors)
        }
        is PanelId.Episode -> {
            val episode = episodes(PanelId.Series(panelId.series).text, null).firstOrNull { it.id == id } ?: throw ServerError.NotFound()
            TitleDetail(episode, emptyList(), versions(series(panelId.series).episodes.firstOrNull { it.id == panelId.id }?.file))
        }
        is PanelId.Season, null -> throw ServerError.NotFound()
    }

    /** A panel's names are its own: the number of the database, when it has it, says more. */
    override suspend fun identity(title: Title, version: String?): Identity? {
        val known = Identity.of(title)?.let { it.copy(name = PanelReply.splitYear(PanelReply.withoutTag(it.name)).first) } ?: return null
        val about = when (val id = PanelId.of(title.id)) {
            is PanelId.Film -> film(id.id).about
            is PanelId.Episode -> series(id.series).about
            else -> null
        }
        return known.copy(ids = Ids(tmdb = about?.tmdb), year = known.year ?: about?.year)
    }

    private fun versions(file: PanelFile?) = listOfNotNull(file?.height?.let { Version("", "", it, false) })

    private fun Title.with(about: PanelAbout?): Title = if (about == null) this else {
        val wide = about.backdrop?.let { Picture(it) } ?: backdrop
        copy(
            overview = about.overview, year = year ?: about.year, ageRating = about.ageRating, score = score ?: about.rating, genres = about.genres,
            poster = poster ?: about.poster?.let { Picture(it) }, backdrop = wide, still = wide,
        )
    }

    override suspend fun seasons(seriesId: String): List<Title> {
        val id = (PanelId.of(seriesId) as? PanelId.Series)?.id ?: return emptyList()
        return series(id).seasons.map { season ->
            Title(PanelId.Season(id, season.number).text, Kind.SEASON, season.name.orEmpty(), seriesId = seriesId, seasonNumber = season.number, poster = season.poster?.let { Picture(it) })
        }.sortedBy { if (it.seasonNumber == 0) Int.MAX_VALUE else it.seasonNumber }
    }

    override suspend fun episodes(seriesId: String, seasonId: String?): List<Title> {
        val id = (PanelId.of(seriesId) as? PanelId.Series)?.id ?: return emptyList()
        val show = listed(true, id).title
        val series = series(id)
        val season = (seasonId?.let(PanelId::of) as? PanelId.Season)?.number
        val wanted = series.episodes.filter { season == null || it.season == season }.sortedBy { if (it.season == 0) 1 else 0 }
        val backdrop = series.about.backdrop?.let { Picture(it) } ?: show.backdrop
        return onDevice {
            wanted.map { e ->
                val key = PanelId.Episode(id, e.id).text
                val watched = database.watched(key)
                Title(
                    key, Kind.EPISODE, PanelReply.episodeName(e.title).orEmpty(), seriesId = seriesId, seriesName = show.name, seasonId = PanelId.Season(id, e.season).text,
                    seasonNumber = e.season, number = e.number, overview = e.overview, runtimeMs = e.file.durationMs.takeIf { it > 0 } ?: watched.durationMs,
                    positionMs = watched.positionMs, played = watched.isPlayed, poster = show.poster, backdrop = backdrop, still = e.still?.let { Picture(it) } ?: backdrop,
                )
            }
        }
    }

    override suspend fun nextUp(seriesId: String): Title? {
        val episodes = episodes(seriesId, null)
        val watched = onDevice { database.watched(episodes.map { it.id }) }
        return WatchRules.next(episodes) { watched[it.id] ?: Watched() }
    }

    /** Names the subscription, on this device only. Null without one. */
    val owner: String? get() = source?.let { "iptv|${mark(it)}" }

    suspend fun place(title: Title): Pair<List<String>, Boolean> = onDevice {
        when (val id = PanelId.of(title.id)) {
            is PanelId.Film -> database.place(false, id.id)
            is PanelId.Episode -> database.place(true, id.series)
            else -> emptyList<String>() to false
        }
    }

    /** Where the file is, behind the lock or not: a download under way goes on once it is shut. The address holds the login: it is made when the title is played, and never kept or logged. */
    suspend fun address(title: Title): String {
        val source = source ?: throw ServerError.NotFound()
        return when (val id = PanelId.of(title.id)) {
            is PanelId.Film -> source.film(id.id, onDevice { database.listed(false, id.id, open = true) }?.container ?: details["m${id.id}"]?.let { film(id.id).file.container }, isEpisode = false)
            is PanelId.Episode -> source.film(id.id, series(id.series).episodes.firstOrNull { it.id == id.id }?.file?.container, isEpisode = true)
            else -> null
        } ?: throw ServerError.NotPlayable()
    }

    // What was watched

    suspend fun progress(title: Title, positionMs: Long, durationMs: Long) {
        if (WatchRules.isFinished(positionMs, durationMs)) return finished(title)
        onDevice { database.progress(title, positionMs, durationMs, System.currentTimeMillis()) }
        changed()
    }

    suspend fun finished(title: Title) {
        val next = runCatching { after(title) }.getOrNull()
        onDevice { database.played(listOf(title), next, System.currentTimeMillis()) }
        title.seriesId?.let { judge(it) }
        changed()
    }

    /** Its poster says "watched" once every episode is. */
    private suspend fun judge(seriesId: String) {
        val episodes = runCatching { episodes(seriesId, null) }.getOrNull() ?: return
        onDevice { database.setSeriesPlayed(seriesId, episodes.isNotEmpty() && episodes.all { it.played }, System.currentTimeMillis()) }
    }

    override suspend fun setPlayed(id: String, played: Boolean) {
        val title = detail(id).title
        val titles = if (title.kind == Kind.SERIES) episodes(id, null) else listOf(title)
        val next = if (title.kind == Kind.EPISODE) runCatching { after(title) }.getOrNull() else null
        onDevice { if (played) database.played(titles, next, System.currentTimeMillis()) else database.unplayed(titles) }
        (if (title.kind == Kind.SERIES) id else title.seriesId)?.let { judge(it) }
        changed()
    }

    override suspend fun setFavorite(id: String, favorite: Boolean) {
        onDevice { database.setFavorite(id, favorite, System.currentTimeMillis()) }
        changed()
    }

    private companion object {
        const val FRESH_MS = 24 * 3_600_000L
        const val RETRY_MS = 900_000L
        const val DETAIL_MS = 600_000L
    }
}
