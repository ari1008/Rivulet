// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import android.content.Context
import android.util.LruCache
import androidx.core.content.edit
import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Vault
import com.ari1008.tribune.data.await
import com.ari1008.tribune.locks.AdultFound
import com.ari1008.tribune.locks.AdultLock
import com.ari1008.tribune.locks.AdultShield
import com.ari1008.tribune.locks.FolderCount
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.TimeUnit

enum class Reading { NOTHING, CHANNELS, GUIDE }

data class LiveState(
    val source: LiveSource? = null,
    val channels: List<Channel> = emptyList(),
    /** The folders, in the order of the list. */
    val groups: List<String> = emptyList(),
    val favorites: Set<String> = emptySet(),
    val reading: Reading = Reading.NOTHING,
    val error: Throwable? = null,
    val guideError: Throwable? = null,
    /** Moves with each new guide, so that a page asks for its programmes again. */
    val guide: Int = 0,
    /** False until the device was looked at. */
    val opened: Boolean = false,
)

/** The one live TV store: the source, its channels and its guide. Nothing here ever opens a channel. */
class LiveTv(context: Context, private val vault: Vault, http: OkHttpClient, private val scope: CoroutineScope, private val adults: AdultLock) {
    private val database by lazy { LiveDatabase(context) }
    private val saved = context.getSharedPreferences("live", Context.MODE_PRIVATE)
    // A panel can take a minute to write its guide.
    private val http = http.newBuilder().readTimeout(120, TimeUnit.SECONDS).build()
    private val _state = MutableStateFlow(LiveState())
    val state = _state.asStateFlow()
    private var job: Job? = null
    /** Every channel, those the adult lock hides included. */
    private var every: List<Channel> = emptyList()
    private var shownThrough: AdultShield? = null

    init { scope.launch { adults.shield.collect { if (every.isNotEmpty() && it != shownThrough) show(every) } } }

    private val recent = LruCache<Int, List<Programme>>(120)

    /** Shows what the device has, then reads again what is old. */
    fun open() {
        if (job?.isActive == true) return
        job = scope.launch {
            if (!_state.value.opened) {
                val source = withContext(Dispatchers.IO) { vault.read("live")?.let { runCatching { EmbyJson.decodeFromString<LiveSource>(it) }.getOrNull() } }
                val channels = if (source == null) emptyList() else withContext(Dispatchers.IO) { runCatching { database.channels() }.getOrDefault(emptyList()) }
                _state.update { it.copy(source = source, favorites = saved.getStringSet("favorites", null).orEmpty().toSet(), opened = true) }
                show(channels)
            }
            val source = _state.value.source ?: return@launch
            val old = System.currentTimeMillis() - FRESH_MS
            if (every.isEmpty() || saved.getLong("listRead", 0) < old) read(source) { list(source) }
            else if (saved.getLong("guideRead", 0) < old) guide(source)
        }
    }

    fun refresh() {
        val source = _state.value.source ?: return
        if (job?.isActive == true) return
        job = scope.launch { read(source) { list(source) } }
    }

    private suspend fun show(channels: List<Channel>) {
        every = channels
        val (visible, groups) = withContext(Dispatchers.Default) {
            val counts = HashMap<String, IntArray>()
            for (c in channels) counts.getOrPut(c.group ?: continue) { IntArray(2) }.let { it[0]++; if (c.isAdult) it[1]++ }
            adults.note(AdultFound.of(counts.mapValues { FolderCount(it.value[0], it.value[1]) }), "channels")
            val shield = adults.shield.value.also { shownThrough = it }
            val seen = channels.filterNot { shield.hides(listOfNotNull(it.group), it.isAdult) }
            seen to seen.mapNotNullTo(LinkedHashSet()) { it.group }.toList()
        }
        recent.evictAll()
        _state.update { it.copy(channels = visible, groups = groups, guide = it.guide + 1) }
    }

    /** Checks a source before keeping it. Throws what the form explains; the source in use is not touched then. */
    suspend fun connect(source: LiveSource) {
        val (checked, channels) = if (source.isXtream) {
            val account = ask(source.api(null)?.toString()) { it.readBytes().decodeToString() }
            val checked = XtreamReply.account(source, account, System.currentTimeMillis())
            checked to list(checked)
        } else source to list(source)
        job?.cancel()
        withContext(Dispatchers.IO) { database.clear(); vault.write("live", EmbyJson.encodeToString(checked)) }
        saved.edit { remove("guideRead") }
        every = emptyList()
        _state.update { LiveState(checked, favorites = it.favorites, opened = true) }
        job = scope.launch { read(checked) { channels } }
    }

    fun disconnect() {
        job?.cancel()
        vault.write("live", null)
        saved.edit { clear() }
        recent.evictAll()
        every = emptyList()
        adults.forget()
        _state.value = LiveState(opened = true)
        scope.launch(Dispatchers.IO) { runCatching { database.clear() } }
    }

    fun toggleFavorite(channel: Channel) {
        _state.update { it.copy(favorites = if (channel.id in it.favorites) it.favorites - channel.id else it.favorites + channel.id) }
        saved.edit { putStringSet("favorites", _state.value.favorites) }
    }

    private suspend fun read(source: LiveSource, load: suspend () -> List<Channel>) {
        _state.update { it.copy(reading = Reading.CHANNELS, error = null) }
        try {
            val channels = load()
            // The links to the guide in use still hold for the channels that stay.
            val before = every.associate { it.id to it.guideId }
            channels.forEach { it.guideId = before[it.id] ?: 0 }
            withContext(Dispatchers.IO) { database.save(channels) }
            saved.edit { putLong("listRead", System.currentTimeMillis()) }
            show(channels)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            _state.update { it.copy(reading = Reading.NOTHING, error = e) }
            return
        }
        guide(source)
    }

    private suspend fun list(source: LiveSource): List<Channel> {
        val channels = if (source.isXtream) {
            // A list of folders that fails only costs the folders.
            val folders = try { ask(source.api("get_live_categories")?.toString(), XtreamReply::categories) } catch (_: LiveError) { emptyMap() }
            ask(source.api("get_live_streams")?.toString()) { XtreamReply.channels(it, folders) }
        } else {
            val list = ask(source.address, Playlist::read)
            vault.write("listGuide", list.guide)
            list.channels
        }
        return channels.ifEmpty { throw LiveError.NotAList() }
    }

    private suspend fun guide(source: LiveSource) {
        val address = source.guideUrl ?: withContext(Dispatchers.IO) { vault.read("listGuide") }
        if (address == null) { _state.update { it.copy(reading = Reading.NOTHING) }; return }
        _state.update { it.copy(reading = Reading.GUIDE, guideError = null) }
        try {
            val now = System.currentTimeMillis()
            val channels = every
            val links = ask(address) { input ->
                val numbers = HashMap<String, Int>()
                val filled = HashSet<Int>()
                var candidates: List<List<String>> = emptyList()
                var links = IntArray(0)
                database.replaceGuide({ channels.forEachIndexed { i, c -> c.guideId = links.getOrElse(i) { 0 } }; channels }) { add ->
                    GuideReader(now - KEPT_BEFORE_MS, now + KEPT_AFTER_MS, wanted = { names ->
                        val matcher = GuideMatcher(names)
                        candidates = channels.map { matcher.ids(it.guideNames) }
                        candidates.flatMapTo(HashSet()) { it }.also { wanted -> wanted.forEach { numbers[it] = numbers.size + 1 } }
                    }) { id, programme -> val n = numbers.getValue(id); filled += n; add(n, programme) }.read(input)
                    // Guides name channels they have nothing for: the best match that has programmes wins.
                    links = IntArray(channels.size) { i -> candidates.getOrNull(i)?.firstNotNullOfOrNull { id -> numbers[id]?.takeIf { it in filled } } ?: 0 }
                }
                links
            }
            check(links.size == channels.size || links.isEmpty())
            saved.edit { putLong("guideRead", now) }
            recent.evictAll()
            _state.update { it.copy(reading = Reading.NOTHING, guide = it.guide + 1) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            _state.update { it.copy(reading = Reading.NOTHING, guideError = e) }
        }
    }

    /** A channel by its id, hidden or not, once the device's list is read: a recording may be what woke the app. */
    suspend fun find(id: String): Channel? {
        open()
        val source = state.first { it.opened }.source ?: return null
        if (every.isEmpty()) withTimeoutOrNull(60_000) { state.first { every.isNotEmpty() || it.source == null } }
        return every.firstOrNull { it.id == id }?.takeIf { source.isXtream || it.url != null }
    }

    /** What was already read of a channel, for a first drawing with no wait. */
    fun known(channel: Channel): List<Programme>? = recent[channel.guideId]

    /** What a channel shows from two hours ago to four days ahead. */
    suspend fun programmes(channel: Channel): List<Programme> {
        val id = channel.guideId
        if (id == 0) return emptyList()
        recent[id]?.let { return it }
        return withContext(Dispatchers.IO) { database.programmes(id, System.currentTimeMillis() - KEPT_BEFORE_MS) }.also { recent.put(id, it) }
    }

    internal suspend fun <T> ask(address: String?, read: (InputStream) -> T): T {
        val url = address?.toHttpUrlOrNull() ?: throw LiveError.NotAList()
        val answer = try {
            http.newCall(Request.Builder().url(url).header("User-Agent", USER_AGENT).build()).await()
        } catch (e: ServerError) {
            throw if (e is ServerError.Certificate) e else LiveError.Unreachable()
        }
        return answer.use {
            when (it.code) {
                in 200..299 -> Unit
                401, 403, 404, 513 -> throw LiveError.WrongLogin()
                else -> throw LiveError.Http(it.code)
            }
            try { runInterruptible(Dispatchers.IO) { read(it.body.byteStream()) } } catch (_: IOException) { throw LiveError.Unreachable() }
        }
    }

    companion object {
        /** Names the app and nobody: some panels refuse a request that names nothing. */
        const val USER_AGENT = "Tribune/${BuildConfig.VERSION_NAME}"
        private const val FRESH_MS = 12 * 3_600_000L
        const val KEPT_BEFORE_MS = 2 * 3_600_000L
        const val KEPT_AFTER_MS = 4 * 86_400_000L
    }
}
