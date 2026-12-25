// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.session.MediaSession
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.subtitles.SubtitleFile
import com.ari1008.tribune.subtitles.SubtitleQuery
import com.ari1008.tribune.subtitles.SubtitleSearch
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** A sound track or a subtitle, as the player's list shows it. */
data class Track(val index: Int, val name: String?)

/** Plays one title after another. What the player's page shows and presses is here; each source says how a title is opened and what it is told. */
@OptIn(UnstableApi::class)
abstract class TitlePlayback(context: Context, protected val app: TribuneApp, sources: MediaSource.Factory) : Player.Listener {
    protected val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val shift = SubtitleShift()
    val player: ExoPlayer = ExoPlayer.Builder(context, ShiftedRenderers(context, shift))
        .setMediaSourceFactory(sources)
        .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
        .setHandleAudioBecomingNoisy(true)
        .setSeekBackIncrementMs(SEEK_MS).setSeekForwardIncrementMs(SEEK_MS)
        .build()
    // The remote's and the headset's play and pause keys come through the session.
    private val session = MediaSession.Builder(context, player).setId("tribune-${System.nanoTime()}").build()

    var title by mutableStateOf<Title?>(null); protected set
    var next by mutableStateOf<Title?>(null); protected set
    var error by mutableStateOf<Throwable?>(null); protected set
    var isPlaying by mutableStateOf(false); protected set
    var isWaiting by mutableStateOf(true); protected set
    var positionMs by mutableLongStateOf(0L); protected set
    var durationMs by mutableLongStateOf(0L); protected set
    var bufferedMs by mutableLongStateOf(0L); protected set
    var audioTracks by mutableStateOf<List<Track>>(emptyList()); protected set
    var subtitles by mutableStateOf<List<Track>>(emptyList()); protected set
    var audioIndex by mutableStateOf<Int?>(null); protected set
    /** Null is no subtitles. */
    var subtitleIndex by mutableStateOf<Int?>(null); protected set
    /** The device has no decoder for the title's sound, and nobody can convert it. */
    var isSilent by mutableStateOf(false); protected set
    /** The next title is played from elsewhere than this one: the page opens it anew. */
    var handOver by mutableStateOf<Title?>(null); protected set
    var size by mutableStateOf(VideoSize.UNKNOWN); private set
    var finished by mutableStateOf(false); protected set
    protected var skips by mutableStateOf<List<SkipRange>>(emptyList())
    val skip: SkipRange? get() = skips.firstOrNull { positionMs in it.startMs until it.endMs - 1500 }

    // Here and not in the class that uses it: the clock below starts before its own fields exist.
    protected val pictures = PictureWatch(limitMs = 3_000, restMs = 5_000)

    /** Tells the person's tracking accounts, from what they do and nothing else. */
    private val scrobbler = app.scrobbler()
    private fun scrobble() {
        val playing = title ?: return
        // Nobody tracks a recording.
        if (owner(playing) != null && player.playbackState == Player.STATE_READY) scrobbler.report(playing, player.playWhenReady, positionMs, durationMs)
    }

    /** Where in the title the player's own zero is: a replay is opened again at each jump. */
    protected var startsAt = 0L

    init {
        player.addListener(this)
        scope.launch {
            while (true) {
                if (!isWaiting || player.isPlaying) positionMs = startsAt + player.currentPosition.coerceAtLeast(0)
                bufferedMs = startsAt + player.bufferedPosition
                tick()
                delay(400)
            }
        }
    }

    /** The subtitles of this device, drawn over whatever plays. */
    val beside = BesideText(scope) { player.currentPosition }

    /** One subtitle at a time, from the title or from this device. */
    fun pickSubtitle(index: Int?) {
        beside.choose(null); chooseSubtitle(index)
        key?.let { app.added.select(it, null) }
        applyDelay()
    }
    fun pickBeside(id: String) {
        if (subtitleIndex != null) chooseSubtitle(null)
        beside.choose(id)
        key?.let { app.added.select(it, id) }
        applyDelay()
    }

    // The delay belongs to one subtitle: another file has its own timing.
    private val track get() = beside.chosen ?: subtitleIndex?.let { "own:$it" }
    private fun applyDelay() { showDelay(track?.let { t -> key?.let { app.added.of(it).delays[t] } } ?: 0) }
    private fun showDelay(ms: Long) { beside.delayMs = ms; shift.ms = ms }
    /** Above zero shows them later. */
    fun delaySubtitles(ms: Long) {
        val kept = ms.coerceIn(-MAX_DELAY_MS, MAX_DELAY_MS)
        showDelay(kept)
        app.added.delay(key ?: return, track ?: return, kept)
    }

    // Subtitles the person adds

    /** Names the title for what is added to it, the same streamed or downloaded. */
    private var key: String? = null
    protected abstract fun owner(title: Title): String?
    open val versionId: String? get() = null
    /** Null when the file cannot be read again: a subscription may allow a single stream. */
    protected open suspend fun fileHash(title: Title): String? = null
    /** What is found online for this title. Nothing is asked before its page opens. */
    var search by mutableStateOf<SubtitleSearch?>(null); private set

    fun addSubtitle(file: SubtitleFile, name: String, language: String?, onlineId: String? = null) {
        val key = key ?: return
        val added = app.added.add(key, file, name, language, onlineId)
        beside.also(listOf(BesideFile(added.id, app.added.file(key, added), added.name, added.language, isAdded = true)))
        pickBeside(added.id)
    }

    fun removeSubtitle(id: String) { beside.remove(id); key?.let { app.added.remove(it, id) }; applyDelay() }

    /** What the services are asked. A server that does not answer still leaves the title's name. */
    suspend fun subtitleQuery(languages: List<String>): SubtitleQuery? {
        val playing = title ?: return null
        val server = app.server.value ?: return null
        val known = withTimeoutOrNull(5_000) { runCatching { app.source(server, playing.id).identity(playing, versionId) }.getOrNull() } ?: Identity.of(playing) ?: return null
        return SubtitleQuery(known, withTimeoutOrNull(5_000) { runCatching { fileHash(playing) }.getOrNull() }, languages)
    }

    protected fun begin(title: Title) {
        scrobbler.stop(positionMs, durationMs)
        beside.clear(); shift.ms = 0
        this.title = title
        val key = owner(title)?.let { "$it|${title.id}" }.also { key = it }
        // Nobody makes subtitles for a recording.
        search = if (key == null) null else SubtitleSearch(scope, app.subtitles.languages, { app.subtitles.sources }, ::subtitleQuery, { file, from, name -> addSubtitle(file, name, from.language, from.id) })
        audioIndex = null; subtitleIndex = null; next = null; skips = emptyList(); finished = false; isSilent = false
        durationMs = title.runtimeMs
        if (key != null) {
            val added = app.added.of(key)
            beside.also(added.files.map { BesideFile(it.id, app.added.file(key, it), it.name, it.language, isAdded = true) })
            added.selected?.let(beside::choose)
            applyDelay()
        }
    }

    /** Without [atMs], starts where it was left. */
    abstract fun open(title: Title, versionId: String?, atMs: Long?)
    abstract fun retry()
    abstract fun chooseAudio(index: Int)
    abstract fun chooseSubtitle(index: Int?)
    /** Lets the title go, once its source knows where it was left. */
    protected abstract fun close()
    /** Twice a second or so. */
    protected open fun tick() = Unit
    /** The picture is there. */
    protected open fun ready() = Unit
    /** Played, paused or moved: the source may want to know. */
    protected open fun moved() = Unit
    protected open fun ended() = Unit

    open fun playNext() { next?.let { open(it, null, atMs = 0) } }

    override fun onPlaybackStateChanged(state: Int) {
        isWaiting = state == Player.STATE_BUFFERING || (state == Player.STATE_IDLE && error == null)
        if (state == Player.STATE_READY) {
            player.duration.takeIf { it != C.TIME_UNSET && it > 0 }?.let { durationMs = it }
            ready()
            scrobble()
        }
        if (state == Player.STATE_ENDED) {
            positionMs = durationMs
            ended()
            scrobbler.stop(positionMs, durationMs)
            if (next != null) playNext() else { close(); finished = true }
        }
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) { if (videoSize.width > 0) size = videoSize }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        this.isPlaying = isPlaying
        if (!isWaiting) moved()
    }

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) { moved(); scrobble() }

    open fun toggle() { if (player.isPlaying || player.playWhenReady && isWaiting) player.pause() else player.play() }

    /** The app leaves the screen. */
    open fun leave() = player.pause()

    open fun seekTo(ms: Long) {
        val target = ms.coerceIn(0, (durationMs - 1000).coerceAtLeast(0))
        player.seekTo(target)
        positionMs = target
        moved()
    }

    fun release() {
        scrobbler.stop(positionMs, durationMs)
        close()
        scope.cancel()
        session.release()
        player.release()
    }

    private companion object { const val SEEK_MS = 10_000L; const val MAX_DELAY_MS = 15_000L }
}
