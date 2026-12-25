// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.MediaSession
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.data.EmbySource
import com.ari1008.tribune.data.EmbyStream
import com.ari1008.tribune.data.PlaybackInfoRequest
import com.ari1008.tribune.data.PlaybackReport
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.data.TICKS_PER_MS
import com.ari1008.tribune.data.Title
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** What the server agreed to send: the file as it is, or a conversion. */
private data class Opening(val url: String, val source: EmbySource, val session: String?, val converted: Boolean)

/**
 * Plays one title after another from an Emby server. Reads the file as it is whenever the device can, and
 * asks the server to convert when it cannot, or when reading it turned out to fail.
 */
@OptIn(UnstableApi::class)
class EmbyPlayback(context: Context, private val app: TribuneApp, private val server: EmbyServer) : Player.Listener {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val profile = deviceProfile(context)
    val player: ExoPlayer = ExoPlayer.Builder(context)
        .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(context, OkHttpDataSource.Factory { app.http.newCall(it) })))
        .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
        .setHandleAudioBecomingNoisy(true)
        .setSeekBackIncrementMs(SEEK_MS).setSeekForwardIncrementMs(SEEK_MS)
        .build()
    // The remote's and the headset's play and pause keys come through the session.
    private val session = MediaSession.Builder(context, player).setId("tribune-${System.nanoTime()}").build()

    var title by mutableStateOf<Title?>(null); private set
    var next by mutableStateOf<Title?>(null); private set
    var error by mutableStateOf<Throwable?>(null); private set
    var isPlaying by mutableStateOf(false); private set
    var isWaiting by mutableStateOf(true); private set
    var positionMs by mutableLongStateOf(0L); private set
    var durationMs by mutableLongStateOf(0L); private set
    var bufferedMs by mutableLongStateOf(0L); private set
    var audioTracks by mutableStateOf<List<EmbyStream>>(emptyList()); private set
    var subtitles by mutableStateOf<List<EmbyStream>>(emptyList()); private set
    var audioIndex by mutableStateOf<Int?>(null); private set
    /** Null is no subtitles. */
    var subtitleIndex by mutableStateOf<Int?>(null); private set
    var finished by mutableStateOf(false); private set
    private var skips by mutableStateOf<List<SkipRange>>(emptyList())
    val skip: SkipRange? get() = skips.firstOrNull { positionMs in it.startMs until it.endMs - 1500 }

    private var opening: Opening? = null
    private var sourceId: String? = null
    private var startedSession: String? = null
    private var loading: Job? = null
    private var lastReport = 0L

    init {
        player.addListener(this)
        scope.launch {
            while (true) {
                if (!isWaiting || player.isPlaying) positionMs = player.currentPosition.coerceAtLeast(0)
                bufferedMs = player.bufferedPosition
                if (player.isPlaying && System.currentTimeMillis() - lastReport >= REPORT_EVERY_MS) report()
                delay(400)
            }
        }
    }

    fun open(title: Title, versionId: String?, fromStart: Boolean) {
        close()
        this.title = title
        sourceId = versionId
        audioIndex = null; subtitleIndex = null; next = null; skips = emptyList(); finished = false
        durationMs = title.runtimeMs
        load(if (fromStart) 0 else title.positionMs, convert = false, first = true)
        // Neither holds the picture back.
        scope.launch { skips = runCatching { server.skips(title.id) }.getOrDefault(emptyList()) }
        scope.launch { next = runCatching { server.after(title) }.getOrNull() }
    }

    fun playNext() { next?.let { open(it, null, fromStart = true) } }
    fun retry() { load(positionMs, convert = opening?.converted ?: false) }

    /** Asks the server how to read the title and starts at [startMs]. */
    private fun load(startMs: Long, convert: Boolean, first: Boolean = false) {
        val playing = title ?: return
        error = null; isWaiting = true; positionMs = startMs
        loading?.cancel()
        loading = scope.launch {
            try {
                val ready = ask(playing, convert)
                stopReporting()
                opening = ready
                if (first) {
                    audioIndex = ready.source.defaultAudioStreamIndex ?: ready.source.mediaStreams.firstOrNull { it.type == "Audio" }?.index
                    subtitleIndex = ready.source.defaultSubtitleStreamIndex?.takeIf { it >= 0 }
                }
                audioTracks = ready.source.mediaStreams.filter { it.type == "Audio" && !it.isExternal }
                // A picture subtitle beside the file cannot be fetched on its own.
                subtitles = ready.source.mediaStreams.filter { it.type == "Subtitle" && (it.isTextSubtitleStream || !it.isExternal) }
                show(ready, startMs, play = first || player.playWhenReady)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = e; isWaiting = false
            }
        }
    }

    private suspend fun ask(title: Title, convert: Boolean): Opening {
        val info = server.playback(title.id) { user ->
            PlaybackInfoRequest(
                user, sourceId, audioStreamIndex = audioIndex, subtitleStreamIndex = if (convert) subtitleIndex ?: -1 else null,
                enableDirectPlay = !convert, deviceProfile = profile,
                // Copying a picture this device just failed to play would fail again.
                allowVideoStreamCopy = if (convert && pictureFailed) false else null,
            )
        }
        val source = info.mediaSources.firstOrNull { it.id == sourceId } ?: info.mediaSources.firstOrNull { it.supportsDirectPlay } ?: info.mediaSources.first()
        if (source.supportsDirectPlay && !convert) return Opening(server.fileUrl(title.id, source, info.playSessionId), source, info.playSessionId, false)
        val url = source.transcodingUrl ?: throw ServerError.NotPlayable()
        return Opening(server.client.resolve(url), source, info.playSessionId, true)
    }

    private var pictureFailed = false

    private fun show(ready: Opening, startMs: Long, play: Boolean) {
        val playing = title ?: return
        val chosen = subtitles.firstOrNull { it.index == subtitleIndex }
        // One text file at a time: each one listed would be fetched before the picture starts.
        val beside = chosen?.takeIf { it.isTextSubtitleStream && (it.isExternal || ready.converted) }?.let {
            MediaItem.SubtitleConfiguration.Builder(Uri.parse(server.subtitleUrl(playing.id, ready.source, it.index)))
                .setMimeType(MimeTypes.APPLICATION_SUBRIP).setLanguage(it.language).setId(SIDE_FILE).setSelectionFlags(C.SELECTION_FLAG_DEFAULT).build()
        }
        val item = MediaItem.Builder().setUri(ready.url)
            .setMimeType(if (ready.converted) MimeTypes.APPLICATION_M3U8 else null)
            .setSubtitleConfigurations(listOfNotNull(beside))
            .setMediaMetadata(MediaMetadata.Builder().setTitle(playing.name).setArtist(playing.seriesName)
                .setArtworkUri((playing.backdrop ?: playing.poster)?.sized(640)?.let(Uri::parse)).build())
            .build()
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().clearOverrides()
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, subtitleIndex == null).build()
        player.setMediaItem(item, startMs)
        player.playWhenReady = play
        player.prepare()
    }

    // Tracks

    fun chooseAudio(index: Int) {
        if (index == audioIndex) return
        audioIndex = index
        // A conversion holds one sound track: the server has to make another.
        if (opening?.converted == true) load(player.currentPosition, convert = true) else applyTracks(player.currentTracks)
    }

    fun chooseSubtitle(index: Int?) {
        if (index == subtitleIndex) return
        fun drawnByServer(i: Int?) = subtitles.firstOrNull { it.index == i }?.isTextSubtitleStream == false
        val before = subtitleIndex
        subtitleIndex = index
        val ready = opening ?: return
        when {
            ready.converted && (drawnByServer(index) || drawnByServer(before)) -> load(player.currentPosition, convert = true)
            index != null && (ready.converted || subtitles.any { it.index == index && it.isExternal }) -> show(ready, player.currentPosition, player.playWhenReady)
            else -> applyTracks(player.currentTracks)
        }
    }

    /** Matches the server's list with what the player found in the file: same order, else same language. */
    private fun applyTracks(tracks: Tracks) {
        val ready = opening ?: return
        val choice = player.trackSelectionParameters.buildUpon().clearOverrides().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, subtitleIndex == null)
        fun pick(type: Int, inFile: List<EmbyStream>, index: Int?) {
            val groups = tracks.groups.filter { it.type == type && it.getTrackFormat(0).id?.contains(SIDE_FILE) != true }
            val place = inFile.indexOfFirst { it.index == index }
            if (place < 0) return
            val group = if (groups.size == inFile.size) groups[place] else groups.firstOrNull { sameLanguage(it.getTrackFormat(0).language, inFile[place].language) }
            group?.let { choice.addOverride(TrackSelectionOverride(it.mediaTrackGroup, 0)) }
        }
        if (!ready.converted) {
            pick(C.TRACK_TYPE_AUDIO, audioTracks, audioIndex)
            if (subtitles.none { it.index == subtitleIndex && it.isExternal }) pick(C.TRACK_TYPE_TEXT, subtitles.filter { !it.isExternal }, subtitleIndex)
        }
        // Left to itself the player may keep a subtitle of the film's own file.
        if (subtitleIndex != null) tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_TEXT && it.getTrackFormat(0).id?.contains(SIDE_FILE) == true }
            ?.let { choice.addOverride(TrackSelectionOverride(it.mediaTrackGroup, 0)) }
        val made = choice.build()
        if (made != player.trackSelectionParameters) player.trackSelectionParameters = made
    }

    // Player.Listener

    override fun onTracksChanged(tracks: Tracks) {
        if (tracks.isEmpty) return
        applyTracks(tracks)
        // The player goes on without a sound or a picture it cannot read, so silence has to be noticed here.
        val picture = tracks.containsType(C.TRACK_TYPE_VIDEO) && !tracks.isTypeSupported(C.TRACK_TYPE_VIDEO, true)
        val sound = tracks.containsType(C.TRACK_TYPE_AUDIO) && !tracks.isTypeSupported(C.TRACK_TYPE_AUDIO, true)
        if ((picture || sound) && opening?.converted == false) {
            pictureFailed = picture
            load(positionMs, convert = true)
        }
    }

    override fun onPlayerError(error: PlaybackException) {
        val decoding = error.errorCode in 3000..4999
        if (opening?.converted == false && decoding) {
            pictureFailed = true
            load(positionMs, convert = true)
        } else {
            this.error = error
            isWaiting = false
        }
    }

    override fun onPlaybackStateChanged(state: Int) {
        isWaiting = state == Player.STATE_BUFFERING || (state == Player.STATE_IDLE && error == null)
        if (state == Player.STATE_READY) {
            player.duration.takeIf { it != C.TIME_UNSET && it > 0 }?.let { durationMs = it }
            if (startedSession != opening?.session) startReporting()
        }
        if (state == Player.STATE_ENDED) {
            positionMs = durationMs
            if (next != null) playNext() else { close(); finished = true }
        }
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        this.isPlaying = isPlaying
        if (startedSession != null && !isWaiting) report()
    }

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) { if (startedSession != null) report() }

    // Moves

    fun toggle() { if (player.isPlaying || player.playWhenReady && isWaiting) player.pause() else player.play() }

    fun seekTo(ms: Long) {
        val target = ms.coerceIn(0, (durationMs - 1000).coerceAtLeast(0))
        player.seekTo(target)
        positionMs = target
        if (startedSession != null) report()
    }

    // What the server is told. It writes the resume point and the watched mark from this alone.

    private fun state(ready: Opening): PlaybackReport? {
        return PlaybackReport(
            title?.id ?: return null, ready.source.id, ready.session ?: return null, positionMs * TICKS_PER_MS,
            isPaused = !player.playWhenReady, playMethod = if (ready.converted) "Transcode" else "DirectPlay",
        )
    }

    private val turn = Mutex()

    /** One after the other: a server that hears "stopped" before the last position keeps the wrong one. */
    private fun send(what: suspend () -> Unit) {
        app.background.launch(start = CoroutineStart.UNDISPATCHED) { turn.withLock { runCatching { what() } } }
    }

    private fun startReporting() {
        val report = opening?.let(::state) ?: return
        startedSession = report.playSessionId
        lastReport = System.currentTimeMillis()
        send { server.report("", report) }
    }

    private fun report() {
        val report = opening?.let(::state) ?: return
        lastReport = System.currentTimeMillis()
        send { server.report("/Progress", report) }
    }

    /** In the app's own scope: the screen is already leaving when this is sent. */
    private fun stopReporting() {
        val ready = opening ?: return
        val report = state(ready)
        val started = startedSession != null
        startedSession = null
        opening = null
        send {
            if (report != null && started) {
                runCatching { server.report("/Stopped", report) }
                server.changed()
            }
            if (ready.converted && ready.session != null) runCatching { server.stopConversion(ready.session) }
        }
    }

    private fun close() {
        loading?.cancel()
        stopReporting()
        pictureFailed = false
        player.stop()
        player.clearMediaItems()
    }

    fun release() {
        close()
        scope.cancel()
        session.release()
        player.release()
    }

    private companion object {
        const val SIDE_FILE = "tribune-side-file"
        const val SEEK_MS = 10_000L
        const val REPORT_EVERY_MS = 10_000L
    }
}

/** "fre", "fra" and "fr" are one language. */
internal fun sameLanguage(a: String?, b: String?): Boolean {
    fun short(code: String?): String? {
        val lower = code?.lowercase()?.takeIf { it.isNotEmpty() && it != "und" } ?: return null
        return BIBLIOGRAPHIC[lower] ?: java.util.Locale.getISOLanguages().firstOrNull { it == lower || java.util.Locale(it).isO3Language == lower } ?: lower
    }
    return short(a) != null && short(a) == short(b)
}

private val BIBLIOGRAPHIC = mapOf(
    "fre" to "fr", "ger" to "de", "dut" to "nl", "gre" to "el", "chi" to "zh", "cze" to "cs", "rum" to "ro", "slo" to "sk", "per" to "fa", "ice" to "is",
)
