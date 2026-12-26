// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.downloads

import com.ari1008.tribune.films.IptvFilms
import com.ari1008.tribune.people.AgeRating
import kotlinx.coroutines.flow.flatMapLatest
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.util.AtomicFile
import androidx.core.content.edit
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.data.await
import com.ari1008.tribune.films.WatchRules
import com.ari1008.tribune.live.LiveTv
import com.ari1008.tribune.player.deviceProfile
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.util.UUID
import java.util.concurrent.TimeUnit

data class DownloadSettings(val overMobile: Boolean = false, val quality: Int = 0, val removesWatched: Boolean = false)

/** The transfer stopped for a reason only the person can settle. */
private class Stopped(val trouble: Trouble) : Exception()
/** The panel said no: asked again later, not often. */
private class Refused : Exception()

/**
 * The titles kept on this device. The server's come one after the other, and the subscription's one at a time beside them:
 * a panel's account often plays a single stream, which is given up at once to whatever is watched.
 */
class DownloadCenter(private val context: Context, private val app: TribuneApp, private val scope: CoroutineScope) {
    private val folder = File(context.filesDir, "downloads").apply { mkdirs() }
    private val index = AtomicFile(File(context.filesDir, "downloads.json"))
    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }
    private val saved = context.getSharedPreferences("downloads", Context.MODE_PRIVATE)

    private val _settings = MutableStateFlow(DownloadSettings(saved.getBoolean("overMobile", false), saved.getInt("quality", 0), saved.getBoolean("removesWatched", false)))
    val settings: StateFlow<DownloadSettings> = _settings.asStateFlow()

    private val first = runCatching { json.decodeFromString<DownloadsFile>(index.readFully().decodeToString()) }.getOrDefault(DownloadsFile())
    private val _all = MutableStateFlow(first.downloads.map {
        if (it.state == DownloadState.DONE) it
        else it.copy(received = file(it)?.length() ?: 0, state = if (it.state == DownloadState.RUNNING) DownloadState.WAITING else it.state)
    })
    val all: StateFlow<List<Download>> = _all.asStateFlow()
    private val seen = MutableStateFlow(first.seen)

    /** A lane is at work: whatever keeps the app alive meanwhile watches this. */
    private val _isBusy = MutableStateFlow(false)
    val isBusy: StateFlow<Boolean> = _isBusy.asStateFlow()

    private class Lane { var job: Job? = null; var current: String? = null; val bell = Channel<Unit>(Channel.CONFLATED) }
    private val lanes = listOf(Lane(), Lane())
    private val notBefore = HashMap<String, Long>()
    private val waits = HashMap<String, Int>()
    /** A subscription that refuses one film would refuse the next: the whole queue waits, or each of them would ask in turn. */
    private var lineRefusedUntil = 0L
    private val network = context.getSystemService(ConnectivityManager::class.java)

    /** Once, when the app starts: goes on with what was cut short. */
    fun start() {
        scope.launch(Dispatchers.IO) {
            folder.list()?.toList()?.let { DownloadRules.orphans(it, first.downloads) }?.forEach { File(folder, it).delete() }
            // The bytes received are counted from the file itself: only what else changes is worth writing.
            combine(all.map { list -> list.map { if (it.state == DownloadState.DONE) it else it.copy(received = 0, prepared = 0) } }.distinctUntilChanged(), seen) { d, s -> DownloadsFile(d, s) }
                .conflate().collect(::write)
        }
        runCatching {
            network.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) { scope.launch { networkChanged() } }
            })
        }
        scope.launch { app.line.isTaken.collect { if (it) giveUpTheLine() else { delay(LINE_REST_MS); wake() } } }
        scope.launch { app.server.collect { if (it != null) { wake(); tell() } } }
        // The subscription is read from the device before its films can be asked for.
        if (first.downloads.any { it.isPanel && !it.isOver }) app.home.live.open()
        scope.launch { app.subscription.flatMapLatest { it.live.state }.map { it.source != null }.distinctUntilChanged().collect { if (it) wake() } }
    }

    private fun write(file: DownloadsFile) {
        val out = try { index.startWrite() } catch (_: IOException) { return }
        try { out.write(json.encodeToString(file).toByteArray()); index.finishWrite(out) } catch (_: IOException) { index.failWrite(out) }
    }

    fun change(settings: DownloadSettings) {
        _settings.value = settings
        saved.edit { putBoolean("overMobile", settings.overMobile); putInt("quality", settings.quality); putBoolean("removesWatched", settings.removesWatched) }
        networkChanged()
    }

    // What the person asks

    fun owner(server: MediaServer?, id: String): String? = if (id.startsWith(PanelId.SOURCE)) app.films.owner else server?.of(id)?.owner
    private fun server(owner: String): MediaServer? = app.server(owner)
    fun find(owner: String?, title: String): Download? = _all.value.firstOrNull { it.owner == owner && it.title.id == title }
    /** The finished file of a title, if it is here. */
    fun ready(owner: String?, title: String): Download? = find(owner, title)?.takeIf { it.state == DownloadState.DONE && file(it)?.exists() == true }
    /** Whether the person here is a child this title is not for. Only what is on the device can tell: a server is asked by itself. */
    fun isNotForChild(id: String): Boolean = _all.value.firstOrNull { it.title.id == id }?.let { !suits(it) } ?: false
    fun suits(download: Download): Boolean { val age = app.people.state.value.childAge ?: return true; return !download.isPanel && AgeRating.suits(download.title.ageRating, age) }
    fun file(download: Download): File? = download.file?.let { File(folder, it) }
    fun side(file: SideFile) = File(folder, file.file)

    /** [version] is the one picked on the page, when the server has several. */
    fun add(titles: List<Title>, version: String? = null) {
        scope.launch {
            for (title in titles) {
                val owner = owner(app.server.value, title.id) ?: continue
                val known = find(owner, title.id)
                if (known != null) { if (known.state == DownloadState.FAILED) resume(known.id); continue }
                val panel = title.id.startsWith(PanelId.SOURCE)
                val (folders, isAdult) = if (panel) app.films.place(title) else emptyList<String>() to false
                _all.update { it + Download(UUID.randomUUID().toString(), owner, title, if (panel || title.song != null) 0 else _settings.value.quality, version?.ifEmpty { null }, folders = folders, isAdult = isAdult) }
            }
            wake()
        }
    }

    fun pause(id: String) {
        change(id) { if (it.isOver) it else it.copy(state = DownloadState.PAUSED) }
        lanes.firstOrNull { it.current == id }?.job?.cancel()
        wake()
    }

    fun resume(id: String) {
        notBefore.remove(id); waits.remove(id)
        lineRefusedUntil = 0
        change(id) { if (it.state == DownloadState.DONE) it else it.copy(state = DownloadState.WAITING, trouble = null, refusals = 0) }
        wake()
    }

    fun remove(ids: Collection<String>) {
        val gone = _all.value.filter { it.id in ids }
        _all.update { it - gone.toSet() }
        lanes.filter { it.current in ids }.forEach { it.job?.cancel() }
        scope.launch(Dispatchers.IO) { folder.listFiles()?.filter { it.name.substringBefore('.') in ids }?.forEach { it.delete() } }
        gone.forEach { it.job?.let { job -> server(it.owner)?.let { s -> scope.launch { runCatching { s.downloads.forget(job) } } } } }
        wake()
    }

    /** With the subscription goes the lock's code: what it hid could never be reached again. */
    fun removeAdults() = remove(adults().map { it.id })
    fun adults() = _all.value.filter { it.owner == app.home.films.owner && it.isHidden(app.adults.shield.value.copy(isOpen = false)) }

    private fun change(id: String, how: (Download) -> Download) = _all.update { list -> list.map { if (it.id == id) how(it) else it } }

    // The work

    private fun allowsNetwork(): Boolean {
        val now = network.getNetworkCapabilities(network.activeNetwork ?: return false) ?: return false
        return now.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) && (_settings.value.overMobile || now.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED))
    }

    private var allowed = false

    /** Android says it for the slightest change of signal: only a change of right counts. */
    private fun networkChanged() {
        val now = allowsNetwork()
        if (now == allowed) return
        allowed = now
        if (now) {
            // What a panel refused still waits its time.
            _all.value.forEach { if (it.refusals == 0) notBefore.remove(it.id) }
            wake()
            scope.launch { tell() }
        }
        // Android keeps a transfer on the network it began on, but not for one that must not be paid for.
        else if (network.activeNetwork != null) lanes.forEach { it.job?.cancel() }.also { wake() }
    }

    private fun waiting(panel: Boolean) = _all.value.filter { !it.isOver && it.isPanel == panel && if (panel) app.films(it.owner) != null else server(it.owner) != null }
    private val hasWork get() = waiting(false).isNotEmpty() || waiting(true).isNotEmpty()

    /** Goes on with whatever can go on. Harmless when nothing can. */
    fun wake() {
        if (!hasWork) return
        for ((i, lane) in lanes.withIndex()) {
            if (waiting(i == 1).isEmpty()) continue
            if (lane.job?.isActive == true) { lane.bell.trySend(Unit); continue }
            val before = lane.job
            lane.job = scope.launch {
                before?.join()
                try { work(lane, i == 1) } finally { lane.current = null; settle(i == 1) }
            }.also { job -> job.invokeOnCompletion { scope.launch { rest() } } }
        }
        if (lanes.any { it.job?.isActive == true }) {
            _isBusy.value = true
            if (allowsNetwork()) DownloadService.start(context)
        }
    }

    private fun rest() {
        if (lanes.any { it.job?.isActive == true }) return
        _isBusy.value = false
        // Told by the system once there is a network it may use, even if the app was closed meanwhile.
        if (hasWork) WaitingJob.schedule(context, _settings.value.overMobile, soon = _all.value.any { it.state == DownloadState.NO_WIFI }) else WaitingJob.cancel(context)
    }

    /** Stopped by the system. */
    fun stop() = lanes.forEach { it.job?.cancel() }

    /** What was cut short is waiting again, unless the person paused it. */
    private fun settle(panel: Boolean) { if (panel) app.line.touch(); waitAgain(panel) }
    /** Uses the subscription's stream now. */
    val takesLine get() = lanes[1].current != null
    private fun waitAgain(panel: Boolean) = _all.update { list ->
        list.map { if (it.isPanel == panel && it.state == DownloadState.RUNNING) it.copy(state = if (panel && app.line.isTaken.value) DownloadState.LINE_BUSY else DownloadState.WAITING) else it }
    }

    private fun giveUpTheLine() {
        lanes[1].job?.cancel()
        waiting(true).forEach { d -> change(d.id) { it.copy(state = DownloadState.LINE_BUSY) } }
    }

    private suspend fun work(lane: Lane, panel: Boolean) {
        while (true) {
            val mine = waiting(panel)
            if (mine.isEmpty()) return
            if (!allowsNetwork()) return mine.forEach { d -> change(d.id) { it.copy(state = DownloadState.NO_WIFI) } }
            if (panel && app.line.isTaken.value) return giveUpTheLine()
            mine.filter { it.state == DownloadState.NO_WIFI || it.state == DownloadState.LINE_BUSY }.forEach { d -> change(d.id) { it.copy(state = DownloadState.WAITING) } }
            val now = System.currentTimeMillis()
            val held = if (panel) lineRefusedUntil else 0
            val next = if (now < held) null else mine.firstOrNull { (notBefore[it.id] ?: 0) <= now }
            if (next == null) {
                withTimeoutOrNull(maxOf(held, mine.minOf { notBefore[it.id] ?: 0 }) - now) { lane.bell.receive() }
                continue
            }
            lane.current = next.id
            try {
                advance(next.id)
                waits.remove(next.id)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failed(next.id, e)
            }
            lane.current = null
        }
    }

    private fun failed(id: String, error: Exception) {
        val trouble = when (error) {
            is Stopped -> error.trouble
            is ServerError.SignedOut -> Trouble.SIGNED_OUT
            is ServerError.NotFound -> Trouble.GONE
            is ServerError.NotPlayable -> Trouble.NOT_CONVERTED
            else -> null
        }
        if (error is Refused) lineRefusedUntil = System.currentTimeMillis() + DownloadRules.refusalWaitMs((_all.value.firstOrNull { it.id == id }?.refusals ?: 0) + 1)
        if (trouble == Trouble.NOT_CONVERTED) return startOver(id)
        change(id) { d ->
            when {
                trouble != null -> d.copy(state = DownloadState.FAILED, trouble = trouble)
                error is Refused && d.refusals + 1 >= DownloadRules.REFUSALS -> d.copy(state = DownloadState.FAILED, trouble = Trouble.REFUSED)
                error is Refused -> d.copy(state = DownloadState.NO_ANSWER, refusals = d.refusals + 1).also { notBefore[id] = System.currentTimeMillis() + DownloadRules.refusalWaitMs(it.refusals) }
                else -> {
                    val tries = (waits[id] ?: 0) + 1
                    waits[id] = tries
                    notBefore[id] = System.currentTimeMillis() + (10_000L shl (tries - 1).coerceAtMost(6)).coerceAtMost(600_000)
                    d.copy(state = DownloadState.NO_ANSWER)
                }
            }
        }
    }

    /** Asked again, it is a new conversion that is wanted: the old one leads nowhere. */
    private fun startOver(id: String) {
        val old = _all.value.firstOrNull { it.id == id } ?: return
        change(id) { it.copy(state = DownloadState.FAILED, trouble = Trouble.NOT_CONVERTED, file = null, job = null, pieces = null, total = null, tag = null, received = 0, prepared = 0) }
        scope.launch(Dispatchers.IO) {
            file(old)?.delete()
            old.job?.let { job -> server(old.owner)?.let { runCatching { it.downloads.forget(job) } } }
        }
    }

    private fun films(download: Download) = app.films(download.owner) ?: throw ServerError.NotFound()
    /** Takes one download as far as it can go now. */
    private suspend fun advance(id: String) {
        var download = _all.value.firstOrNull { it.id == id } ?: return
        if (download.isPanel) {
            if (download.file == null) {
                val file = "$id.${films(download).address(download.title).substringBefore('?').substringAfterLast('.')}"
                val kept = keepPicture(download)
                change(id) { it.copy(file = file, title = kept) }
            }
            // The address holds the login: made here, and never kept.
            val request = Request.Builder().url(films(download).address(download.title)).header("User-Agent", LiveTv.USER_AGENT)
            fetch(id, request)
            return done(id)
        }
        val server = server(download.owner) ?: throw ServerError.Unreachable()
        if (download.file == null) { plan(server, download); download = _all.value.firstOrNull { it.id == id } ?: return }
        if (download.pieces != null) { fetchPieces(server, id); return done(id) }
        val conversion = download.job
        if (conversion == null) { server.downloads.ready(download.title.id, download.sourceId); fetch(id, server.downloads.original(download.title.id, download.sourceId)); return done(id) }

        // The server forgot it, or gave it up: the title itself is still there.
        val progress = try { server.downloads.progress(conversion) } catch (_: ServerError.NotFound) { throw ServerError.NotPlayable() }
        if (progress != null) {
            change(id) { if (it.isOver) it else it.copy(state = DownloadState.PREPARING, prepared = progress) }
            notBefore[id] = System.currentTimeMillis() + CONVERSION_ASK_MS
            return
        }
        if (download.subtitles.isEmpty()) {
            val files = server.downloads.sideFiles(conversion).mapIndexedNotNull { i, (stream, request) -> save("$id.$i.srt", request)?.let { SideFile(it, stream.language, stream.displayTitle) } }
            change(id) { it.copy(subtitles = files) }
        }
        fetch(id, server.downloads.converted(conversion))
        done(id)
        runCatching { server.downloads.forget(conversion) }
    }

    /** Everything the title needs to be watched with no server: its version, its subtitles, its marks and its poster. */
    private suspend fun plan(server: MediaServer, download: Download) {
        val id = download.id
        if (!runCatching { server.downloads.isAllowed() }.getOrDefault(true)) throw Stopped(Trouble.NOT_ALLOWED)
        val plan = server.downloads.plan(download.title.id)
        val source = plan.sources.let { all -> all.firstOrNull { it.id == download.sourceId } ?: all.firstOrNull() } ?: throw ServerError.NotFound()
        val convert = download.quality > 0 && (source.bitrate ?: Long.MAX_VALUE) > download.quality * 1000L
        val inPieces = convert && server.downloads.convertsInPieces
        val job = if (convert && !inPieces) server.downloads.convert(download.title.id, source.id, download.quality) ?: throw Stopped(Trouble.NOT_CONVERTED) else null
        val texts = server.downloads.besides(source, convert)
        val files = texts.mapNotNull { stream -> save("$id.${stream.index}.srt", server.downloads.subtitle(download.title.id, source, stream.index))?.let { SideFile(it, stream.language, stream.displayTitle) } }
        val readable = deviceProfile(context).directPlayProfiles.first().audioCodec.split(',')
        val sounds = source.mediaStreams.filter { it.type == "Audio" }
        val title = plan.title.let { if (it.kind == Kind.EPISODE) it.copy(seriesName = it.seriesName ?: download.title.seriesName) else if (download.title.song != null) download.title else it }
        change(id) {
            it.copy(
                title = title, sourceId = source.id, total = if (convert) null else source.size, job = job, pieces = if (inPieces) Pieces() else null, subtitles = files, skips = plan.skips,
                file = "$id.${if (inPieces) "ts" else if (convert) "mp4" else source.container?.substringBefore(',')?.ifEmpty { null } ?: "mkv"}",
                isSilent = title.song == null && !convert && sounds.isNotEmpty() && sounds.none { s -> s.codec?.lowercase() in readable },
            )
        }
        val kept = keepPicture(_all.value.firstOrNull { it.id == id } ?: return)
        change(id) { it.copy(title = kept) }
    }

    /** The poster and the still beside the film, as their addresses need a network. */
    private suspend fun keepPicture(download: Download): Title {
        suspend fun keep(picture: Picture?, name: String, width: Int): Picture? {
            if (picture == null) return null
            if (picture.address.startsWith("file:")) return picture
            val file = runCatching { save("${download.id}.$name", Request.Builder().url(picture.sized(width))) }.getOrNull() ?: return picture
            return Picture(Uri.fromFile(File(folder, file)).toString())
        }
        val title = download.title
        val still = keep(title.still ?: title.backdrop, "still", 640)
        return title.copy(poster = keep(title.poster, "poster", 480), still = still, backdrop = still, logo = null)
    }

    /** A small file, or null when the server does not have it. */
    private suspend fun save(name: String, request: Request.Builder): String? {
        app.http.newCall(request.build()).await().use { answer ->
            if (!answer.isSuccessful) return null
            withContext(Dispatchers.IO) { File(folder, name).outputStream().use { out -> answer.body.byteStream().use { it.copyTo(out) } } }
        }
        return name
    }

    private suspend fun fetch(id: String, request: Request.Builder) {
        val start = _all.value.firstOrNull { it.id == id } ?: throw CancellationException()
        val file = file(start) ?: return
        change(id) { if (it.isOver) it else it.copy(state = DownloadState.RUNNING) }
        var have = withContext(Dispatchers.IO) { file.length() }
        if (have > 0 && have == start.total) return
        if (have > 0) { request.header("Range", "bytes=$have-"); start.tag?.let { request.header("If-Range", it) } }
        val call = app.http.newCall(request.build())
        coroutineScope {
            // A read that waits for the network would hold the subscription's stream for half a minute.
            val guard = launch { try { awaitCancellation() } finally { call.cancel() } }
            call.await().use { answer ->
                if (answer.code == 416) { withContext(Dispatchers.IO) { file.delete() }; throw ServerError.Http(416) }
                if (!answer.isSuccessful) {
                    if (start.isPanel && answer.code != 404 && answer.code != 410) throw Refused()
                    DownloadRules.trouble(answer.code)?.let { throw Stopped(it) }
                    throw ServerError.Http(answer.code)
                }
                val total = DownloadRules.total(answer.code, answer.header("Content-Range"), answer.body.contentLength())
                if (answer.code == 206 && start.total != null && total != null && total != start.total && have > 0) {
                    // Another file under the same name.
                    withContext(Dispatchers.IO) { file.delete() }
                    change(id) { it.copy(total = null, tag = null) }
                    throw ServerError.Http(416)
                }
                if (answer.code != 206) have = 0
                if (total != null && folder.usableSpace < total - have + DownloadRules.MARGIN) throw Stopped(Trouble.NO_SPACE)
                val tag = answer.header("ETag")?.takeIf { !it.startsWith("W/") } ?: answer.header("Last-Modified")
                change(id) { it.copy(total = total ?: it.total, tag = tag, refusals = 0) }
                withContext(Dispatchers.IO) {
                    FileOutputStream(file, have > 0).use { out ->
                        val piece = ByteArray(1 shl 16)
                        val from = answer.body.byteStream()
                        var shown = 0L
                        while (true) {
                            ensureActive()
                            val read = try { from.read(piece) } catch (_: IOException) { ensureActive(); throw ServerError.Unreachable() }
                            if (read < 0) break
                            try { out.write(piece, 0, read) } catch (e: IOException) { throw if (folder.usableSpace < DownloadRules.MARGIN) Stopped(Trouble.NO_SPACE) else e }
                            have += read
                            val now = System.currentTimeMillis()
                            if (now - shown > 700) { shown = now; val received = have; change(id) { it.copy(received = received) } }
                        }
                    }
                }
                if (total != null && have < total) throw ServerError.Unreachable()
                change(id) { it.copy(received = have, total = have) }
            }
            guard.cancel()
        }
    }

    /** The server may make a piece while it is waited for, which takes a slow one longer than any other answer. */
    private val patient by lazy { app.http.newBuilder().readTimeout(2, TimeUnit.MINUTES).build() }

    /** Puts the pieces end to end, from the first that is missing. */
    private suspend fun fetchPieces(server: MediaServer, id: String) {
        val start = _all.value.firstOrNull { it.id == id } ?: throw CancellationException()
        val file = file(start) ?: return
        change(id) { if (it.isOver) it else it.copy(state = DownloadState.RUNNING) }
        val pieces = server.downloads.pieces(start.title.id, start.sourceId, start.quality) ?: throw ServerError.NotPlayable()
        try {
            // Cut otherwise than last time, they would not follow what is here.
            var have = start.pieces?.takeIf { it.of == pieces.all.size && it.bytes <= file.length() } ?: Pieces()
            have = have.copy(of = pieces.all.size)
            withContext(Dispatchers.IO) {
                RandomAccessFile(file, "rw").use { out ->
                    out.setLength(have.bytes)
                    out.seek(have.bytes)
                    var shown = 0L
                    for (i in have.done until have.of) {
                        if (folder.usableSpace < DownloadRules.MARGIN + ((have.expected ?: have.bytes) - have.bytes)) throw Stopped(Trouble.NO_SPACE)
                        val size = try { piece(pieces.all[i], out) } catch (e: ServerError.Http) {
                            // The length of a film is often rounded up, and nothing is left for the last one.
                            if (i > 0 && i == have.of - 1) 0 else if (i == have.done && (waits[id] ?: 0) >= CONVERSION_TRIES) throw ServerError.NotPlayable() else throw e
                        }
                        have = Pieces(i + 1, have.of, have.bytes + size)
                        waits.remove(id)
                        val now = System.currentTimeMillis()
                        if (now - shown > 700 || i == have.of - 1) { shown = now; val there = have; change(id) { it.copy(pieces = there, received = there.bytes, total = there.expected) } }
                    }
                }
            }
            change(id) { it.copy(received = have.bytes, total = have.bytes) }
        } finally {
            withContext(NonCancellable) { withTimeoutOrNull(5_000) { runCatching { pieces.close() } } }
        }
    }

    private suspend fun piece(request: Request.Builder, out: RandomAccessFile): Long = coroutineScope {
        val call = patient.newCall(request.build())
        val guard = launch { try { awaitCancellation() } finally { call.cancel() } }
        val size = call.await().use { answer ->
            if (!answer.isSuccessful) throw ServerError.Http(answer.code)
            val from = answer.body.byteStream()
            val some = ByteArray(1 shl 16)
            var got = 0L
            while (true) {
                ensureActive()
                val read = try { from.read(some) } catch (_: IOException) { ensureActive(); throw ServerError.Unreachable() }
                if (read < 0) break
                try { out.write(some, 0, read) } catch (e: IOException) { throw if (folder.usableSpace < DownloadRules.MARGIN) Stopped(Trouble.NO_SPACE) else e }
                got += read
            }
            got
        }
        guard.cancel()
        if (size == 0L) throw ServerError.Http(500)
        size
    }

    private fun done(id: String) = change(id) { it.copy(state = DownloadState.DONE, trouble = null) }

    // What was watched

    /** What the player opens: the file's own title, at the place left last. */
    fun title(download: Download, known: Title?): Title {
        val here = seen.value.firstOrNull { it.owner == download.owner && it.title == download.title.id }
        val base = known?.copy(poster = download.title.poster, still = download.title.still, backdrop = download.title.backdrop) ?: download.title
        return if (here == null) base else base.copy(positionMs = if (WatchRules.hasResumePoint(here.positionMs, here.durationMs)) here.positionMs else 0, played = here.isPlayed)
    }

    fun next(download: Download): Download? = DownloadRules.after(download.title, download.owner, _all.value)

    fun watched(download: Download, positionMs: Long, durationMs: Long, isOver: Boolean) {
        val isPlayed = WatchRules.isFinished(positionMs, durationMs)
        if (download.isPanel) {
            app.background.launch { runCatching { if (isPlayed && isOver) films(download).finished(download.title) else if (!isPlayed) films(download).progress(download.title, positionMs, durationMs) } }
        } else if (isPlayed || WatchRules.hasResumePoint(positionMs, durationMs)) {
            seen.update { DownloadRules.note(it, Seen(download.owner, download.title.id, if (isPlayed) 0 else positionMs, durationMs, isPlayed, System.currentTimeMillis())) }
        }
        change(download.id) { it.copy(title = it.title.copy(positionMs = if (isPlayed || !WatchRules.hasResumePoint(positionMs, durationMs)) 0 else positionMs, played = it.title.played || isPlayed, runtimeMs = durationMs.takeIf { d -> d > 0 } ?: it.title.runtimeMs)) }
        if (!isOver) return
        if (isPlayed && _settings.value.removesWatched && download.title.kind == Kind.EPISODE) remove(listOf(download.id))
        scope.launch { tell() }
    }

    private val telling = Mutex()

    /** Tells the server what was watched without it, unless it saw something later from another device. */
    private suspend fun tell() = telling.withLock {
        for (owner in seen.value.map { it.owner }.distinct()) app.server(owner)?.let { tell(it) }
    }

    private suspend fun tell(server: MediaServer) {
        var told = false
        for (entry in seen.value.filter { it.owner == server.owner }) {
            try {
                if (server.downloads.lastSeen(entry.title) < entry.at) {
                    server.downloads.tell(entry.title, entry.positionMs, entry.isPlayed)
                    told = true
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // Gone from the server: nobody to tell. Anything else is for next time.
                if (e !is ServerError.NotFound) break
            }
            seen.update { it - entry }
        }
        if (told) server.changed()
    }

    private companion object {
        const val CONVERSION_ASK_MS = 5_000L
        /** A server that fails this often at the same piece will not make it. */
        const val CONVERSION_TRIES = 4
        /** A panel takes a moment to see that a stream is over. */
        const val LINE_REST_MS = 3_000L
    }
}
