// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.downloads.Conversion
import android.util.LruCache
import com.ari1008.tribune.alerts.LikedTitle
import com.ari1008.tribune.catalog.CatalogPage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/** Everything Tribune asks a Plex server. [locate] finds it again when it no longer answers where it was. */
class PlexServer(
    account: Account, private val device: Device, http: OkHttpClient, private val route: PlexRoute, tag: ServerTag? = null, private val locate: suspend (Account) -> Account? = { null },
) : MediaServer {
    override var account = account; private set
    override val owner get() = "${account.serverId}|${account.userId}"
    override val downloads = PlexDownloads(this)
    override val music by lazy { PlexMusic(this) }
    override val photos by lazy { PlexPhotos(this) }
    override val remembered = LruCache<String, Any>(60)
    private val _changes = MutableStateFlow(0)
    override val changes: StateFlow<Int> = _changes.asStateFlow()
    override fun changed() = _changes.update { it + 1 }

    /** The address kept is often the one of home: away from there, nobody waits long for it. */
    private val http = http.newBuilder().connectTimeout(6, TimeUnit.SECONDS).build()
    internal val names = PlexRoute.names(device)
    private val moving = Mutex()
    private var lastSearch = 0L

    private val host = PlexRoute.host(tag?.name)
    internal fun address(path: String) = PlexRoute.address(path, host)

    init { way() }
    private fun way() { route[host] = PlexRoute.Way(PlexRoute.base(account.serverUrl), account.token) }

    // Requests

    internal suspend fun send(method: String, path: String, vararg query: Pair<String, String?>, profile: String? = null): String {
        val before = account
        return try { once(method, path, query, profile) } catch (e: ServerError) {
            // Its address or its token changed, such as when leaving home.
            if (e !is ServerError.Unreachable && e !is ServerError.Certificate && e !is ServerError.SignedOut || !moved(before)) throw e
            once(method, path, query, profile)
        }
    }

    private suspend fun once(method: String, path: String, query: Array<out Pair<String, String?>>, profile: String?): String = withContext(Dispatchers.IO) {
        val url = address(path).toHttpUrl().newBuilder().apply { query.forEach { (n, v) -> if (v != null) addQueryParameter(n, v) } }.build()
        val request = Request.Builder().url(PlexRoute.real(url, PlexRoute.Way(PlexRoute.base(account.serverUrl), account.token)).newBuilder().removeAllQueryParameters("X-Plex-Token").build())
            .method(method, if (method == "PUT" || method == "POST") okhttp3.RequestBody.EMPTY else null).header("Accept", "application/json").header("X-Plex-Token", account.token)
        names.forEach { (n, v) -> request.header(n, v) }
        if (profile != null) request.header("X-Plex-Client-Profile-Extra", profile)
        http.newCall(request.build()).await().use {
            when (it.code) {
                in 200..299 -> try { it.body.string() } catch (_: IOException) { throw ServerError.Unreachable() }
                401, 403 -> throw ServerError.SignedOut()
                404 -> throw ServerError.NotFound()
                else -> throw ServerError.Http(it.code)
            }
        }
    }

    /** Whether the server is now elsewhere than [before]. All the requests that failed together share one search. */
    private suspend fun moved(before: Account): Boolean = moving.withLock {
        if (account !== before) return true
        if (System.currentTimeMillis() - lastSearch < SEARCH_EVERY_MS) return false
        lastSearch = System.currentTimeMillis()
        val found = runCatching { locate(account) }.getOrNull() ?: return false
        if (found.serverUrl == account.serverUrl && found.token == account.token) return false
        account = found
        way()
        true
    }

    /** Goes to the best address there is from here, once at each start: the last one may be Plex's slow relay. */
    suspend fun settle() { moved(account) }

    internal suspend fun get(path: String, vararg query: Pair<String, String?>): PlexBox =
        read(send("GET", path, *query))
    internal fun read(answer: String): PlexBox = try { PlexJson.decodeFromString<PlexAnswer>(answer).box } catch (_: SerializationException) { throw ServerError.NotFound() }

    private fun List<PlexItem>.titles() = mapNotNull(PlexMapper::title)
    private fun type(library: Library) = if (library.kind == Kind.SERIES) "2" else "1"

    // The library

    override suspend fun libraries(): List<Library> = get("library/sections").folders.mapNotNull(PlexMapper::library)

    /** A row that fails is left out; only a server that does not answer at all is an error. */
    override suspend fun home(): Home = coroutineScope {
        // The server keeps this answer for an address it has already seen, even after something was watched.
        val resume = async { runCatching { get("hubs/continueWatching", START, "X-Plex-Container-Size" to "24", "_" to "${System.currentTimeMillis()}").let { box -> box.hubs.flatMap { it.items } + box.items }.titles() }.getOrDefault(emptyList()) }
        val libraries = libraries()
        val rows = libraries.map { library ->
            async {
                Row(library, runCatching {
                    get("library/sections/${library.id}/all", "type" to type(library), "sort" to if (library.kind == Kind.SERIES) "episode.addedAt:desc" else "addedAt:desc", START, "X-Plex-Container-Size" to "24").items.titles()
                }.getOrDefault(emptyList()))
            }
        }.awaitAll().filter { it.titles.isNotEmpty() }
        val candidates = rows.flatMap { it.titles.take(4) }.filter { it.backdrop != null && !it.played }
        val day = System.currentTimeMillis() / 86_400_000
        Home(candidates.getOrNull((day % candidates.size.coerceAtLeast(1)).toInt()) ?: resume.await().firstOrNull(), resume.await(), rows, libraries)
    }

    override suspend fun titles(library: Library, sort: Sort, unwatchedOnly: Boolean, start: Int, limit: Int): TitlePage {
        val box = get(
            "library/sections/${library.id}/all", "type" to type(library), "sort" to when (sort) {
                Sort.TITLE -> "titleSort"; Sort.ADDED -> "addedAt:desc"; Sort.RELEASED -> "originallyAvailableAt:desc"; Sort.RATING -> "audienceRating:desc"
            },
            (if (library.kind == Kind.SERIES) "unwatchedLeaves" else "unwatched") to "1".takeIf { unwatchedOnly }, "X-Plex-Container-Start" to "$start", "X-Plex-Container-Size" to "$limit",
        )
        return TitlePage(box.items.titles(), box.totalSize ?: box.items.size)
    }

    override suspend fun entries(library: Library, start: Int, limit: Int): CatalogPage {
        val box = get("library/sections/${library.id}/all", "type" to type(library), "sort" to "titleSort", "includeGuids" to "1", "X-Plex-Container-Start" to "$start", "X-Plex-Container-Size" to "$limit")
        return CatalogPage(box.items.mapNotNull(PlexMapper::entry), box.totalSize ?: box.items.size, box.items.size)
    }

    /** What is asked of each library in turn, one that fails being left out. */
    private suspend fun everywhere(ask: suspend (Library) -> List<PlexItem>): List<PlexItem> = coroutineScope {
        libraries().map { async { runCatching { ask(it) }.getOrDefault(emptyList()) } }.awaitAll().flatten()
    }

    override suspend fun sagas(): List<Title> = everywhere { get("library/sections/${it.id}/collections", START, "X-Plex-Container-Size" to "300").items }.titles().sortedBy { it.name.lowercase() }
    override suspend fun saga(id: String): List<Title> = get("library/collections/$id/children").items.titles()

    private suspend fun likedItems() = everywhere { get("library/sections/${it.id}/all", "type" to type(it), "userRating>>" to "${PlexMapper.LIKED.toInt()}", "sort" to "titleSort", "includeGuids" to "1", START, "X-Plex-Container-Size" to "200").items }
    override suspend fun favorites(): List<Title> = likedItems().titles()
    override suspend fun liked(): List<LikedTitle> = likedItems().mapNotNull { item -> PlexMapper.ids(item).imdb?.let { LikedTitle(item.type == "show", item.title, it) } }

    override suspend fun search(text: String): List<Title> = get("hubs/search", "query" to text, "limit" to "30").hubs
        .filter { it.type == "movie" || it.type == "show" || it.type == "episode" }.flatMap { it.items }.titles().distinctBy { it.id }

    /** [id] is a filter such as "actor=49", or "actor=" and a name where the server gave no number. */
    override suspend fun withPerson(id: String): List<Title> = coroutineScope {
        val job = id.substringBefore('=')
        val who = id.substringAfter('=').let { known ->
            if (known.toLongOrNull() != null) known
            else get("hubs/search", "query" to known, "limit" to "10").hubs.filter { it.type == job }.flatMap { it.folders }.firstOrNull { it.tag.equals(known, true) }?.id ?: return@coroutineScope emptyList()
        }
        listOf("1", "2").map { type -> async { runCatching { get("library/all", "type" to type, job to who).items }.getOrDefault(emptyList()) } }.awaitAll().flatten().titles().sortedByDescending { it.year ?: 0 }
    }

    internal suspend fun item(id: String): PlexItem =
        get("library/metadata/$id", "includeOnDeck" to "1", "includeMarkers" to "1", "includeGuids" to "1").items.firstOrNull() ?: throw ServerError.NotFound()

    override suspend fun detail(id: String): TitleDetail = PlexMapper.detail(item(id)) ?: throw ServerError.NotFound()

    /** Special episodes (season 0) go last. */
    override suspend fun seasons(seriesId: String): List<Title> = get("library/metadata/$seriesId/children").items.filter { it.type == "season" }.titles()
        .sortedBy { if (it.seasonNumber == 0) Int.MAX_VALUE else it.seasonNumber ?: Int.MAX_VALUE - 1 }

    override suspend fun episodes(seriesId: String, seasonId: String?): List<Title> =
        (if (seasonId == null) get("library/metadata/$seriesId/allLeaves") else get("library/metadata/$seasonId/children")).items.titles()

    override suspend fun nextUp(seriesId: String): Title? = item(seriesId).onDeck?.items?.firstOrNull()?.let(PlexMapper::title)

    override suspend fun similar(id: String): List<Title> = get("library/metadata/$id/related", "count" to "20").let { box -> box.hubs.flatMap { it.items }.ifEmpty { box.items } }
        .filter { it.type == "movie" || it.type == "show" }.titles().distinctBy { it.id }.take(20)

    override suspend fun setPlayed(id: String, played: Boolean) { send("GET", if (played) ":/scrobble" else ":/unscrobble", "key" to id, LIBRARY); changed() }
    override suspend fun setFavorite(id: String, favorite: Boolean) { send("PUT", ":/rate", "key" to id, LIBRARY, "rating" to if (favorite) "10" else "-1"); changed() }

    override suspend fun identity(title: Title, version: String?): Identity? {
        val known = Identity.of(title) ?: return null
        val item = item(title.id)
        val media = item.media.firstOrNull { it.id == version } ?: item.media.firstOrNull()
        val own = PlexMapper.ids(item)
        val series = title.seriesId?.takeIf { title.kind == Kind.EPISODE }?.let { id -> runCatching { item(id) }.getOrNull() }
        return known.copy(
            year = if (known.episode == null) known.year else series?.year, ids = if (known.episode == null) own else series?.let(PlexMapper::ids) ?: Ids.NONE,
            episode = known.episode?.copy(ids = own), fileName = media?.let { PlexMapper.source(item, it) }?.path?.substringAfterLast('/')?.substringAfterLast('\\'),
            framesPerSecond = media?.parts?.firstOrNull()?.streams?.firstOrNull { it.streamType == 1 }?.frameRate,
        )
    }

    // Playback

    /** The pieces of a title last asked for: an address is made of the file's own path, which a source has no room for. */
    private val files = ConcurrentHashMap<String, PlexPart>()
    private fun keep(item: PlexItem) { if (files.size > 60) files.clear(); for (media in item.media) media.parts.firstOrNull()?.let { files["${item.ratingKey}|${media.id}"] = it } }
    private fun part(titleId: String, version: String?): PlexPart? = files["$titleId|$version"] ?: files.entries.firstOrNull { version == null && it.key.startsWith("$titleId|") }?.value

    override suspend fun skips(id: String): List<SkipRange> = PlexMapper.skips(item(id))
    override fun resolve(serverRelative: String) = address(serverRelative)
    override val isReachedByAppOnly get() = true

    override suspend fun playback(id: String, ask: (userId: String) -> PlaybackInfoRequest): PlaybackInfo {
        val wanted = ask(account.userId)
        val item = item(id).also(::keep)
        val session = UUID.randomUUID().toString()
        val sources = item.media.map { PlexMapper.source(item, it) }
        val chosen = sources.firstOrNull { it.id == wanted.mediaSourceId } ?: sources.firstOrNull() ?: throw ServerError.NotPlayable()
        val ordered = listOf(chosen) + sources.filter { it !== chosen }
        if (wanted.enableDirectPlay) ordered.firstOrNull { wanted.deviceProfile.reads(it) && (wanted.mediaSourceId == null || it === chosen) }?.let { return PlaybackInfo(listOf(it.copy(supportsDirectPlay = true)), session) }
        return PlaybackInfo(listOf(convert(item, chosen, wanted, session)), session)
    }

    private suspend fun convert(item: PlexItem, source: EmbySource, wanted: PlaybackInfoRequest, session: String): EmbySource {
        val profile = wanted.deviceProfile
        val target = profile.transcodingProfiles.first()
        val text = (wanted.subtitleStreamIndex ?: source.defaultSubtitleStreamIndex)?.let { i -> source.mediaStreams.firstOrNull { it.index == i } }
        // The app draws a text beside the file; any other, and everything on a Chromecast, goes into the picture.
        val isDrawn = text != null && !(text.isExternal && text.isTextSubtitleStream && profile.subtitleProfiles.isNotEmpty())
        // Plex reads the choice of tracks from the file's own settings, not from the request.
        part(item.ratingKey!!, source.id)?.id?.let { part ->
            wanted.audioStreamIndex?.let { runCatching { send("PUT", "library/parts/$part", "audioStreamID" to "$it", "allParts" to "1") } }
            if (wanted.subtitleStreamIndex != null || text != null) runCatching { send("PUT", "library/parts/$part", "subtitleStreamID" to "${text?.index ?: 0}", "allParts" to "1") }
        }
        val copies = wanted.allowVideoStreamCopy != false && !isDrawn
        val codecs = if (copies) target.videoCodec else "h264"
        // HEVC is only cut into MP4 pieces.
        val container = if ("hevc" in codecs) "mp4" else "mpegts"
        val kbps = (wanted.maxStreamingBitrate / 1000).takeIf { wanted.maxStreamingBitrate < MAX_BITRATE }
        val limits = profile.codecProfiles.flatMap { codec -> codec.conditions.filter { it.property == "Width" || it.property == "VideoBitDepth" }
            .map { "add-limitation(scope=videoCodec&scopeName=${codec.codec}&type=upperBound&name=${if (it.property == "Width") "video.width" else "video.bitDepth"}&value=${it.value}&replace=true)" } }
        val query = names + listOfNotNull(
            "path" to "/library/metadata/${item.ratingKey}", "mediaIndex" to "${item.media.indexOfFirst { it.id == source.id }}", "partIndex" to "0", "offset" to "0",
            "protocol" to "hls", "fastSeek" to "1", "directPlay" to "0", "directStream" to if (copies) "1" else "0", "directStreamAudio" to "1",
            "videoCodec" to codecs, "audioCodec" to target.audioCodec, "videoQuality" to "100", "videoResolution" to if (copies && kbps == null) "4096x2160" else "1920x1080",
            "maxVideoBitrate" to "${kbps ?: if (copies) 200_000 else 20_000}", "audioChannels" to target.maxAudioChannels,
            "subtitles" to if (isDrawn) "burn" else "none", "subtitleSize" to "100", "context" to "streaming", "location" to "lan", "session" to session,
            "autoAdjustQuality" to "0", "hasMDE" to "1", "X-Plex-Client-Profile-Name" to "Generic",
            "X-Plex-Client-Profile-Extra" to (listOf("add-transcode-target(type=videoProfile&context=streaming&protocol=hls&container=$container&videoCodec=$codecs&audioCodec=${target.audioCodec}&replace=true)") + limits).joinToString("+"),
        )
        // Asked for a stream before it has decided on one, the server refuses, or never starts.
        val decision = get("video/:/transcode/universal/decision", *query.toTypedArray())
        if ((decision.generalDecisionCode ?: 0) >= 2000 && (decision.transcodeDecisionCode ?: 2000) >= 2000) throw ServerError.NotPlayable()
        val address = this.address("video/:/transcode/universal/start.m3u8").toHttpUrl().newBuilder().apply { query.forEach { (n, v) -> addQueryParameter(n, v) } }.build()
        return source.copy(
            supportsTranscoding = true, transcodingUrl = "${address.encodedPath}?${address.encodedQuery}",
            // A text inside the file is out of the app's reach once the file is converted.
            mediaStreams = source.mediaStreams.map { if (it.type == "Subtitle" && !it.isExternal) it.copy(isTextSubtitleStream = false) else it },
        )
    }

    override fun fileUrl(titleId: String, source: EmbySource, session: String?): String =
        address(part(titleId, source.id)?.key ?: throw ServerError.NotPlayable()).toHttpUrl().newBuilder().apply { if (session != null) addQueryParameter("X-Plex-Session-Identifier", session) }.build().toString()

    override fun subtitleUrl(titleId: String, source: EmbySource, index: Int): String =
        address(part(titleId, source.id)?.streams?.firstOrNull { it.id == index }?.key ?: throw ServerError.NotFound()).toHttpUrl().newBuilder().setQueryParameter("encoding", "utf-8").build().toString()
    /** Sent as it is on the disk. */
    override fun subtitleType(stream: EmbyStream) = when (stream.codec) { "ass", "ssa" -> "text/x-ssa"; "vtt", "webvtt" -> "text/vtt"; else -> super.subtitleType(stream) }

    override fun file(titleId: String, version: String?): Request.Builder = Request.Builder().url(address(part(titleId, version)?.key ?: throw ServerError.NotFound()))

    override suspend fun report(event: PlaybackEvent, report: PlaybackReport) {
        val state = if (event == PlaybackEvent.STOPPED) "stopped" else if (report.isPaused) "paused" else "playing"
        timeline(report.itemId, report.positionTicks / TICKS_PER_MS, state, report.playSessionId.takeIf { report.playMethod == "DirectPlay" })
    }
    internal suspend fun timeline(id: String, positionMs: Long, state: String, session: String? = null) {
        send("GET", ":/timeline", "ratingKey" to id, "key" to "/library/metadata/$id", LIBRARY, "state" to state, "time" to "$positionMs", "X-Plex-Session-Identifier" to session)
    }

    override suspend fun stopConversion(session: String) { send("GET", "video/:/transcode/universal/stop", "session" to session) }

    /** What the account's list of devices keeps is taken away by whoever signed in, see [PlexSignIn.signOut]. */
    override suspend fun signOut() = Unit

    internal fun address(titleId: String, version: String?) = part(titleId, version)
    internal suspend fun itemForPlaying(id: String) = item(id).also(::keep)

    private companion object {
        val START = "X-Plex-Container-Start" to "0"
        val LIBRARY = "identifier" to "com.plexapp.plugins.library"
        const val SEARCH_EVERY_MS = 20_000L
    }
}

/** Plex leaves it to the app to know what it reads. */
internal fun DeviceProfile.reads(source: EmbySource): Boolean {
    val video = source.mediaStreams.firstOrNull { it.type == "Video" }
    val sound = source.mediaStreams.firstOrNull { it.type == "Audio" && it.index == source.defaultAudioStreamIndex } ?: source.mediaStreams.firstOrNull { it.type == "Audio" }
    fun String.has(what: String?) = what == null || split(',').any { it == what }
    val fits = codecProfiles.filter { it.codec == video?.codec }.flatMap { it.conditions }.none { it.property == "Width" && (video?.width ?: 0) > it.value.toInt() }
    return fits && directPlayProfiles.any { it.container.has(source.container?.lowercase()) && it.videoCodec.has(video?.codec) && it.audioCodec.has(sound?.codec?.let { c -> if (c == "pcm") "pcm_s16le" else c }) }
}

/** What a Plex server is asked for a download: the file as it is. */
class PlexDownloads(private val server: PlexServer) : ServerDownloads {
    /** The server says so itself when it refuses. */
    override suspend fun isAllowed() = true
    override suspend fun plan(id: String): DownloadPlan {
        val item = server.itemForPlaying(id)
        return DownloadPlan(PlexMapper.title(item) ?: throw ServerError.NotFound(), item.media.map { PlexMapper.source(item, it) }, PlexMapper.skips(item))
    }
    /** After a restart nothing is known of the title yet, and its address has to be asked for again. */
    override suspend fun ready(titleId: String, sourceId: String?) { if (server.address(titleId, sourceId) == null) server.itemForPlaying(titleId) }
    override fun original(titleId: String, sourceId: String?): Request.Builder = server.file(titleId, sourceId).let { it.url(it.build().url.newBuilder().setQueryParameter("download", "1").build()) }
    override fun subtitle(titleId: String, source: EmbySource, index: Int): Request.Builder = Request.Builder().url(server.subtitleUrl(titleId, source, index))

    // Plex keeps one queue of conversions for each device.

    /** Takes over the one already asked for. Null when the server refuses, which it does without a Plex Pass. */
    override suspend fun convert(titleId: String, sourceId: String?, kbps: Int): Conversion? = try {
        val queue = server.read(server.send("POST", "downloadQueue")).queues.firstOrNull()?.id ?: throw ServerError.NotPlayable()
        val key = "/library/metadata/$titleId"
        val known = server.get("downloadQueue/$queue/items").queued.firstOrNull { it.key == key && it.status !in OVER }?.id
        val versions = if (known == null) server.item(titleId).media.map { it.id } else emptyList()
        val item = known ?: server.read(server.send(
            "POST", "downloadQueue/$queue/add", "keys" to key, "mediaIndex" to versions.indexOf(sourceId).takeIf { it >= 0 && versions.size > 1 }?.toString(), "maxVideoBitrate" to "$kbps", profile = PROFILE,
        )).added.firstOrNull()?.id
        item?.let { Conversion("$queue", "$it") } ?: throw ServerError.NotPlayable()
    } catch (e: ServerError) {
        // The title was read a moment ago with the same token: what is refused is the conversion.
        if (e is ServerError.SignedOut || e is ServerError.NotFound || e is ServerError.Http && e.status in 400..499) null else throw e
    }

    override suspend fun progress(conversion: Conversion): Int? {
        val item = server.get("downloadQueue/${conversion.job}/items/${conversion.item}").queued.firstOrNull { "${it.id}" == conversion.item } ?: throw ServerError.NotFound()
        return when (item.status) {
            "available" -> null
            in OVER -> throw ServerError.NotPlayable()
            else -> (item.work?.progress ?: 0.0).toInt().coerceIn(0, 100)
        }
    }

    override fun converted(conversion: Conversion): Request.Builder = Request.Builder().url(server.address("downloadQueue/${conversion.job}/item/${conversion.item}/media"))
        .apply { server.names.forEach { (n, v) -> header(n, v) } }

    /** Removes the copy and stops its making, never the library's file. */
    override suspend fun forget(conversion: Conversion) { server.send("DELETE", "downloadQueue/${conversion.job}/items/${conversion.item}") }

    private companion object {
        val OVER = setOf("error", "expired")
        /** Lets a small HEVC film be put in its new file as it is. */
        const val PROFILE = "append-transcode-target-codec(type=videoProfile&context=static&protocol=http&videoCodec=hevc)"
    }

    override suspend fun lastSeen(id: String): Long = (server.item(id).lastViewedAt ?: 0) * 1000
    override suspend fun tell(id: String, positionMs: Long, isPlayed: Boolean) { if (isPlayed) server.setPlayed(id, true) else server.timeline(id, positionMs, "stopped") }
}
