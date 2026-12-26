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
import com.ari1008.tribune.locks.FolderLock
import com.ari1008.tribune.people.Viewer
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.encodeToString
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request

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
    val choices: LiveChoices = LiveChoices(),
    /** Null until a page asked for the countries. */
    val lineup: CountryLineup? = null,
    /** Every folder the subscription gave, those left out included. */
    val tallies: List<FolderTally> = emptyList(),
    val backups: List<BackupGuide> = emptyList(),
    /** The guides that could not be read, by key. */
    val failedGuides: Set<String> = emptySet(),
    /** Moves with each new guide, so that a page asks for its programmes again. */
    val guide: Int = 0,
    /** False until the device was looked at. */
    val opened: Boolean = false,
)

/** The one live TV store: the source, its channels and its guide. Nothing here ever opens a channel. */
class LiveTv(context: Context, private val vault: Vault, http: OkHttpClient, private val scope: CoroutineScope, private val adults: AdultLock,
    private val locks: FolderLock, private val isMetered: () -> Boolean = { false }, /** Channels planned to be recorded: always read. */ private val inUse: () -> Set<String> = { emptySet() },
    /** Whose favorites and lists: null for the first person. */ private val viewer: () -> String? = { null },
    /** Who added this subscription for themselves; null for the home's. */ private val own: String? = null,
) {
    private val database by lazy { LiveDatabase(context, name("live") + ".db") }
    private fun name(base: String) = Viewer.key(base, own)
    private val saved = context.getSharedPreferences(name("live"), Context.MODE_PRIVATE)
    private val _hasSource = MutableStateFlow(name("live") in vault.names())
    /** Known at once, before anything is read. */
    val hasSource = _hasSource.asStateFlow()
    // A panel can take a minute to write its guide.
    private val http = http.newBuilder().readTimeout(120, TimeUnit.SECONDS).build()
    private val _state = MutableStateFlow(LiveState())
    val state = _state.asStateFlow()
    private var job: Job? = null
    /** Every channel, those the adult lock hides included. */
    private var every: List<Channel> = emptyList()
    private var shownThrough: Pair<AdultShield, Set<String>>? = null

    init { scope.launch { combine(adults.shield, locks.state) { shield, locked -> shield to locked.hidden }.collect { if (every.isNotEmpty() && it != shownThrough) show(every) } } }

    private val recent = LruCache<String, List<Programme>>(120)
    /** Which programmes are a channel's, in each guide kept, and the guides from the first to ask to the last. */
    @Volatile private var links: Map<Int, Map<String, Int>> = emptyMap()
    @Volatile private var order: List<Int> = listOf(OWN)
    private var index: Deferred<Index>? = null

    /** Shows what the device has, then reads again what is old. */
    fun open() {
        if (job?.isActive == true) return
        job = scope.launch {
            if (!_state.value.opened) {
                val source = withContext(Dispatchers.IO) { vault.read(name("live"))?.let { runCatching { EmbyJson.decodeFromString<LiveSource>(it) }.getOrNull() } }
                val choices = kept().copy(lists = lists(viewer()))
                val backups = withContext(Dispatchers.IO) { vault.read(name("guides"))?.let { runCatching { EmbyJson.decodeFromString<List<BackupGuide>>(it) }.getOrNull() }.orEmpty() }
                val tallies = saved.getString("folders", null)?.let { runCatching { EmbyJson.decodeFromString<List<FolderTally>>(it) }.getOrNull() }.orEmpty()
                if (source != null) links = withContext(Dispatchers.IO) { runCatching { database.links() }.getOrDefault(emptyMap()) }
                val channels = if (source == null) emptyList() else withContext(Dispatchers.IO) { runCatching { database.channels() }.getOrDefault(emptyList()) }
                _state.update { it.copy(source = source, favorites = favorites(viewer()), choices = choices, backups = backups, tallies = tallies, opened = true) }
                arrange()
                show(channels)
            }
            val source = _state.value.source ?: return@launch
            val old = System.currentTimeMillis() - FRESH_MS
            if (every.isEmpty() || saved.getLong("listRead", 0) < old) read(source) { list(renewed(source)) }
            else guides(source, force = false)
        }
    }

    fun refresh() {
        val source = _state.value.source ?: return
        if (job?.isActive == true) return
        job = scope.launch { read(source) { list(renewed(source)) } }
    }

    private suspend fun show(channels: List<Channel>) {
        every = channels
        index?.cancel(); index = null
        val names = _state.value.choices.names
        val given = _state.value.tallies
        val hasLineup = _state.value.lineup != null
        val (visible, groups, lineup) = withContext(Dispatchers.Default) {
            val tallies = given.ifEmpty { FolderTally.of(channels) }
            adults.note(AdultFound.of(tallies.associate { it.name to FolderCount(it.channels, it.adult) }), name("channels"))
            val shield = adults.shield.value
            val locked = locks.state.value.hidden
            shownThrough = shield to locked
            val seen = channels.mapNotNull { c -> if (shield.hides(listOfNotNull(c.group), c.isAdult) || c.group in locked) null else names[c.id]?.let(c::renamed) ?: c }
            Triple(seen, seen.mapNotNullTo(LinkedHashSet()) { it.group }.toList(), if (hasLineup) CountryLineup(seen) else null)
        }
        recent.evictAll()
        _state.update { it.copy(channels = visible, groups = groups, lineup = lineup, guide = it.guide + 1) }
    }

    /** Reads the countries of the channels, for the pages that list them. */
    fun readCountries() {
        if (_state.value.lineup != null || _state.value.channels.isEmpty()) return
        scope.launch {
            val channels = _state.value.channels
            val lineup = withContext(Dispatchers.Default) { CountryLineup(channels) }
            _state.update { if (it.channels === channels) it.copy(lineup = lineup) else it }
        }
    }

    /** What the names of the channels in sight say, read once for each list. */
    private class Index(channels: List<Channel>) {
        val countries = HashMap<String, String?>()
        val stations = HashMap<String, MutableList<Channel>>()
        init {
            val folders = HashMap<String, String?>()
            for (c in channels) {
                countries[c.id] = ChannelName.countryOf(c, c.group?.let { folders.getOrPut(it) { ChannelName.countryOfFolder(it) } })
                stations.getOrPut(ChannelName.of(c).station) { ArrayList(2) } += c
            }
        }
    }
    private suspend fun index(): Index {
        val channels = _state.value.channels
        return (index ?: scope.async(Dispatchers.Default) { Index(channels) }.also { index = it }).await()
    }

    /** The country of every channel in sight, by its id. */
    suspend fun countries(): Map<String, String?> = index().countries

    /**
     * What several channels show between two times, each read in the first of its guides that says something. [keep]
     * drops at once what is of no use: a whole evening of a big subscription is a hundred thousand programmes.
     */
    suspend fun airings(channels: List<Channel>, from: Long, until: Long, keep: (Programme) -> Boolean): List<Pair<Channel, Programme>> = withContext(Dispatchers.IO) {
        val found = ArrayList<Pair<Channel, Programme>>()
        var left = channels
        for (slot in order) {
            val numbers = links[slot] ?: continue
            val byNumber = HashMap<Int, MutableList<Channel>>()
            for (c in left) numbers[c.id]?.let { byNumber.getOrPut(it) { ArrayList(1) } += c }
            val told = HashSet<Int>()
            for (some in byNumber.keys.sorted().chunked(400)) {
                ensureActive()
                database.airings(some, from, until) { number, programme -> told += number; if (keep(programme)) byNumber.getValue(number).forEach { found += it to programme } }
            }
            left = left.filter { numbers[it.id] !in told }
            if (left.isEmpty()) break
        }
        found
    }

    /** The other copies of a station, in any folder, best picture first; [channel] is one of them. Two countries can use one name, so those that are known must agree. */
    suspend fun copies(channel: Channel): List<Channel> {
        val index = try { index() } catch (e: CancellationException) { currentCoroutineContext().ensureActive(); return listOf(channel) }
        val station = ChannelName.of(channel).station
        val country = index.countries[channel.id]
        if (station.isEmpty()) return listOf(channel)
        return index.stations[station].orEmpty().filter { val other = index.countries[it.id]; country == null || other == null || other == country }.sortedByDescending { ChannelName(it.provided).quality?.ordinal ?: -1 }.ifEmpty { listOf(channel) }
    }

    // The channels and lists each person keeps; the rest of the choices is everyone's

    private fun kept() = saved.getString("choices", null)?.let { runCatching { EmbyJson.decodeFromString<LiveChoices>(it) }.getOrNull() } ?: LiveChoices()
    private fun lists(who: String?): List<ChannelList> = if (who == null) kept().lists else saved.getString(Viewer.key("lists", who), null)?.let { runCatching { EmbyJson.decodeFromString<List<ChannelList>>(it) }.getOrNull() }.orEmpty()
    private fun favorites(who: String?): Set<String> = saved.getStringSet(Viewer.key("favorites", who), null).orEmpty().toSet()
    /** Someone else uses the app. */
    fun reload() { if (_state.value.opened) _state.update { it.copy(favorites = favorites(viewer()), choices = it.choices.copy(lists = lists(viewer()))) } }
    fun forget(who: String) = saved.edit { remove(Viewer.key("favorites", who)); remove(Viewer.key("lists", who)) }

    /** Keeps what the person arranged. Folders chosen anew are read at the next [refresh]. */
    fun choose(how: (LiveChoices) -> LiveChoices) {
        val before = _state.value.choices
        val after = how(before)
        if (after == before) return
        _state.update { it.copy(choices = after) }
        val who = viewer()
        saved.edit {
            putString("choices", EmbyJson.encodeToString(if (who == null) after else after.copy(lists = kept().lists)))
            if (who != null) putString(Viewer.key("lists", who), EmbyJson.encodeToString(after.lists))
        }
        if (after.names != before.names && every.isNotEmpty()) scope.launch { show(every) }
        if (after.freeFirst != before.freeFirst || after.freeGuides != before.freeGuides) { arrange(); reread() }
        else if (after.countries != before.countries) reread()
    }

    fun changeBackups(guides: List<BackupGuide>) {
        val gone = _state.value.backups - guides.toSet()
        vault.write(name("guides"), if (guides.isEmpty()) null else EmbyJson.encodeToString(guides))
        _state.update { it.copy(backups = guides, failedGuides = it.failedGuides - gone.mapTo(HashSet()) { g -> g.key }) }
        saved.edit { gone.forEach { remove("read:${it.key}") } }
        arrange(); reread()
    }

    /** Someone looks at these channels: the guide of their country is worth reading. */
    fun looksAt(channels: List<Channel>) {
        if (!_state.value.choices.freeGuides || channels.isEmpty()) return
        scope.launch {
            val index = try { index() } catch (_: CancellationException) { currentCoroutineContext().ensureActive(); return@launch }
            val seen = channels.take(40).mapNotNullTo(HashSet()) { index.countries[it.id] }.filterTo(HashSet()) { it in FreeGuides.worldCountries }
            if (seen.isNotEmpty()) choose { it.looking(seen) }
        }
    }

    /** Checks a source before keeping it. Throws what the form explains; the source in use is not touched then. */
    suspend fun connect(source: LiveSource) {
        val (checked, channels) = if (source.isXtream) {
            val account = ask(source.api(null)?.toString()) { it.readBytes().decodeToString() }
            val checked = XtreamReply.account(source, account, System.currentTimeMillis())
            checked to list(checked)
        } else source to list(source)
        job?.cancel()
        withContext(Dispatchers.IO) { database.clear(); vault.write(name("live"), EmbyJson.encodeToString(checked)) }
        _hasSource.value = true
        forgetReadings()
        every = emptyList(); links = emptyMap()
        _state.update { LiveState(checked, favorites = it.favorites, choices = it.choices, backups = it.backups, opened = true) }
        job = scope.launch { read(checked) { channels } }
    }

    fun disconnect() {
        job?.cancel()
        vault.write(name("live"), null); vault.write(name("guides"), null); vault.write(name("listGuide"), null)
        _hasSource.value = false
        saved.edit { clear() }
        recent.evictAll()
        every = emptyList(); links = emptyMap(); index = null
        // The locks are the home's.
        if (own == null) { adults.forget(); locks.forget() }
        _state.value = LiveState(opened = true)
        scope.launch(Dispatchers.IO) { runCatching { database.clear() } }
    }

    /** How many streams the subscription plays now, everywhere, as the panel counts them. Null when it does not say, or not at once. */
    suspend fun linesInUse(): Int? {
        val source = _state.value.source?.takeIf { it.isXtream } ?: return null
        return withTimeoutOrNull(3_000) { try { XtreamReply.linesInUse(ask(source.api(null)?.toString()) { it.readBytes().decodeToString() }) } catch (_: LiveError) { null } catch (_: ServerError) { null } }
    }

    fun toggleFavorite(channel: Channel) {
        _state.update { it.copy(favorites = if (channel.id in it.favorites) it.favorites - channel.id else it.favorites + channel.id) }
        saved.edit { putStringSet(Viewer.key("favorites", viewer()), _state.value.favorites) }
    }

    private suspend fun read(source: LiveSource, load: suspend () -> List<Channel>) {
        _state.update { it.copy(reading = Reading.CHANNELS, error = null) }
        try {
            val all = load()
            val (channels, tallies) = withContext(Dispatchers.Default) { chosen(all) to FolderTally.of(all) }
            // Guides are kept for the channels they were read for: new ones need them read again.
            val before = every.mapTo(HashSet()) { it.id }
            if (channels.any { it.id !in before }) forgetReadings()
            withContext(Dispatchers.IO) { database.save(channels) }
            saved.edit { putLong("listRead", System.currentTimeMillis()); putString("folders", EmbyJson.encodeToString(tallies)) }
            _state.update { it.copy(tallies = tallies) }
            show(channels)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            _state.update { it.copy(reading = Reading.NOTHING, error = e) }
            return
        }
        guides(_state.value.source ?: source, force = true)
    }

    /** What the choice of folders leaves, with the channels in use whatever it says. */
    private fun chosen(all: List<Channel>): List<Channel> {
        val state = _state.value
        val choice = state.choices.folders.effective
        if (choice.readsAll) return all
        // What anyone at home keeps, not only who is here now.
        val others = saved.all.keys.filter { it.startsWith(Viewer.key("favorites", "")) || it.startsWith(Viewer.key("lists", "")) }.mapTo(HashSet<String?>()) { it.substringAfterLast('_') } + null
        val kept = others.flatMapTo(HashSet()) { who -> favorites(who) + lists(who).flatMap { it.channels } } + inUse()
        val folders = HashMap<String, Boolean>()
        return all.filter { c -> c.group == null || folders.getOrPut(c.group) { choice.reads(c.group) } || c.id in kept }
            // A choice that leaves nothing would look like a broken subscription.
            .ifEmpty { all }
    }

    /** The account as the panel sees it today: its end, and the clock its past is named by. A panel that does not say costs nothing. */
    private suspend fun renewed(source: LiveSource): LiveSource {
        if (!source.isXtream) return source
        val now = try { XtreamReply.account(source, ask(source.api(null)?.toString()) { it.readBytes().decodeToString() }, System.currentTimeMillis()) } catch (_: LiveError) { return source }
        if (now != source) { withContext(Dispatchers.IO) { vault.write(name("live"), EmbyJson.encodeToString(now)) }; _state.update { it.copy(source = now) } }
        return now
    }

    private suspend fun list(source: LiveSource): List<Channel> {
        val channels = if (source.isXtream) {
            // A list of folders that fails only costs the folders.
            val folders = try { ask(source.api("get_live_categories")?.toString(), XtreamReply::categories) } catch (_: LiveError) { emptyMap() }
            ask(source.api("get_live_streams")?.toString()) { XtreamReply.channels(it, folders) }
        } else {
            val list = ask(source.address, Playlist::read)
            vault.write(name("listGuide"), list.guide)
            list.channels
        }
        return channels.ifEmpty { throw LiveError.NotAList() }
    }

    // Guides

    private var readAgain = false
    /** Reads what is missing after a change, once what runs is done. */
    private fun reread() {
        if (job?.isActive == true) { readAgain = true; return }
        val source = _state.value.source ?: return
        job = scope.launch { guides(source, force = false) }
    }

    private fun forgetReadings() = saved.edit { saved.all.keys.filter { it == "guideRead" || it.startsWith("read:") }.forEach(::remove) }

    /** Each guide keeps its place in the database, whatever comes before it. */
    private fun slot(guide: BackupGuide): Int {
        val name = "slot:${guide.key}"
        saved.getInt(name, 0).let { if (it > 0) return it }
        val next = saved.getInt("slots", 0) + 1
        saved.edit { putInt("slots", next); putInt(name, next) }
        return next
    }

    /** Every guide in use, first to ask first. The public ones wait for the countries of the channels. */
    private fun arrange(free: List<BackupGuide> = this.free) {
        this.free = free
        val state = _state.value
        val public = if (state.choices.freeGuides) free.filter { f -> state.backups.none { it.key == f.key } }.map(::slot) else emptyList()
        order = if (state.choices.freeFirst) public + OWN + state.backups.map(::slot) else listOf(OWN) + state.backups.map(::slot) + public
        recent.evictAll()
        _state.update { it.copy(guide = it.guide + 1) }
    }
    private var free: List<BackupGuide> = emptyList()

    private suspend fun guides(source: LiveSource, force: Boolean) {
        do {
            readAgain = false
            val now = System.currentTimeMillis()
            val old = now - FRESH_MS
            val address = source.guideUrl ?: withContext(Dispatchers.IO) { vault.read(name("listGuide")) }
            val channels = every
            val folders = HashMap<String, String?>()
            val home = CountryLineup.homeCountries().firstOrNull()
            val countries = withContext(Dispatchers.Default) { channels.map { c -> ChannelName.countryOf(c, c.group?.let { folders.getOrPut(it) { ChannelName.countryOfFolder(it) } }) } }
            if (address != null && (force || saved.getLong("guideRead", 0) < old)) {
                _state.update { it.copy(reading = Reading.GUIDE, guideError = null) }
                try {
                    keep(OWN, address, channels, countries, null)
                    saved.edit { putLong("guideRead", now) }
                } catch (e: CancellationException) { throw e } catch (e: Exception) { _state.update { it.copy(guideError = e) } }
            }
            val state = _state.value
            // A channel nothing files under a country is taken for one of the person's own.
            val present = countries.mapNotNullTo(HashSet()) { it ?: home }
            val public = if (state.choices.freeGuides) FreeGuides.of(present, state.choices.countries).filter { f -> state.backups.none { it.key == f.key } } else emptyList()
            arrange(public)
            val fine = withContext(Dispatchers.IO) { runCatching { database.complete(OWN, now, now + 86_400_000L) }.getOrDefault(emptySet()) }
            val settled = HashSet<String>()
            for (guide in state.backups + public) {
                val slot = slot(guide)
                val read = saved.getLong("read:${guide.key}", 0)
                val isPublic = guide.country != null
                // Several megabytes that everyone could wait for: not over a phone's own plan.
                if (read < old && !(isPublic && isMetered())) {
                    val needs = channels.indices.filter { i ->
                        val c = channels[i]
                        (!isPublic || (countries[i] ?: home) == guide.country) && c.id !in settled && (isPublic && state.choices.freeFirst || links[OWN]?.get(c.id).let { it == null || it !in fine })
                    }
                    if (needs.isNotEmpty()) {
                        _state.update { it.copy(reading = Reading.GUIDE) }
                        try {
                            keep(slot, guide.address, needs.map { channels[it] }, needs.map { countries[it] ?: guide.country }, guide.country)
                            saved.edit { putLong("read:${guide.key}", now) }
                            _state.update { it.copy(failedGuides = it.failedGuides - guide.key) }
                        } catch (e: CancellationException) { throw e } catch (_: Exception) { _state.update { it.copy(failedGuides = it.failedGuides + guide.key) } }
                    } else saved.edit { putLong("read:${guide.key}", now) }
                }
                // What this guide knows, the next ones need not say.
                links[slot]?.keys?.let(settled::addAll)
            }
        } while (readAgain)
        _state.update { it.copy(reading = Reading.NOTHING) }
    }

    /** Reads one guide for [channels]: only their programmes are kept. */
    private suspend fun keep(slot: Int, address: String, channels: List<Channel>, countries: List<String?>, only: String?) {
        val now = System.currentTimeMillis()
        val base = slot * LiveDatabase.SLOT
        val found = ask(address) { input ->
            val numbers = HashMap<String, Int>()
            val filled = HashSet<Int>()
            // What can be seen again is worth knowing for days.
            val kept = HashSet<Int>()
            var candidates: List<List<String>> = emptyList()
            database.replaceGuide(slot) { add ->
                GuideReader(now - ARCHIVE_MS, now + KEPT_AFTER_MS, wanted = { names ->
                    val matcher = GuideMatcher(names)
                    candidates = channels.mapIndexed { i, c -> matcher.ids(if (c.provided in c.guideNames) c.guideNames.map { if (it == c.provided) ChannelName.filed(it, c.group) else it } else c.guideNames, countries[i] ?: only) }
                    candidates.flatMapTo(LinkedHashSet()) { it }.also { wanted -> wanted.forEach { numbers[it] = base + numbers.size + 1 } }
                        .also { channels.forEachIndexed { i, c -> if (c.archive != null) candidates[i].forEach { id -> kept += numbers.getValue(id) } } }
                }) { id, programme ->
                    val n = numbers.getValue(id)
                    if (programme.stop > now - KEPT_BEFORE_MS || n in kept) { filled += n; add(n, programme) }
                }.read(input)
                // Guides name channels they have nothing for: the best match that has programmes wins.
                val own = HashMap<String, Int>()
                channels.forEachIndexed { i, c -> candidates.getOrNull(i)?.firstNotNullOfOrNull { id -> numbers[id]?.takeIf { it in filled } }?.let { own[c.id] = it } }
                share(own, channels, countries)
                own
            }
        }
        links = links + (slot to found)
        recent.evictAll()
        _state.update { it.copy(guide = it.guide + 1) }
    }

    /** "FR: TF1 4K" that the guide does not know shows what "FR: TF1 HD" has. */
    private fun share(links: HashMap<String, Int>, channels: List<Channel>, countries: List<String?>) {
        if (links.isEmpty() || links.size == channels.size) return
        val names = channels.mapIndexed { i, c -> ChannelName.of(c).station.ifEmpty { null }?.let { "${countries[i]}|$it" } }
        val donors = HashMap<String, Int>()
        channels.forEachIndexed { i, c -> links[c.id]?.let { guide -> names[i]?.let { donors.putIfAbsent(it, guide) } } }
        channels.forEachIndexed { i, c -> if (c.id !in links) names[i]?.let(donors::get)?.let { links[c.id] = it } }
    }

    /** A channel by its id, hidden or not, once the device's list is read: a recording may be what woke the app. */
    suspend fun find(id: String): Channel? {
        open()
        val source = state.first { it.opened }.source ?: return null
        if (every.isEmpty()) withTimeoutOrNull(60_000) { state.first { every.isNotEmpty() || it.source == null } }
        return every.firstOrNull { it.id == id }?.takeIf { source.isXtream || it.url != null }
    }

    /** What was already read of a channel, for a first drawing with no wait. */
    fun known(channel: Channel): List<Programme>? = recent[channel.id]

    /** What a channel shows, from hours ago, or days when it can be seen again, to four days ahead. */
    suspend fun programmes(channel: Channel): List<Programme> {
        recent[channel.id]?.let { return it }
        val guides = order.mapNotNull { links[it]?.get(channel.id) }
        if (guides.isEmpty()) return emptyList()
        val from = System.currentTimeMillis() - if (channel.archive == null) KEPT_BEFORE_MS else minOf(ARCHIVE_MS, channel.archive.days * 86_400_000L)
        return withContext(Dispatchers.IO) { guides.map { database.programmes(it, from) }.reduce { first, second -> GuideBlend.blend(first, second, channel) } }.also { recent.put(channel.id, it) }
    }

    /** A programme that is over or began, to see from its start. Null when the channel no longer keeps it, or is out of sight. */
    suspend fun replay(id: ReplayId, evenHidden: Boolean = false): Replay? {
        val channel = find(id.channel)?.takeIf { c -> (evenHidden || _state.value.channels.any { it.id == c.id }) && c.archive?.covers(id.start, System.currentTimeMillis()) == true } ?: return null
        val source = _state.value.source
        return Replay(channel, id.title, id.start, id.stop, channel.url ?: source?.stream(channel.id.removePrefix("xc")) ?: return null, source?.zone)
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
        private const val OWN = 0
        const val KEPT_BEFORE_MS = 4 * 3_600_000L
        /** Days of the past take room: those of the channels that can be seen again only. */
        const val ARCHIVE_MS = 3 * 86_400_000L
        const val KEPT_AFTER_MS = 4 * 86_400_000L
    }
}
