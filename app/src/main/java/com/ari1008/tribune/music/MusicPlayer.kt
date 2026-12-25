// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.music

import android.content.Context
import android.media.MediaCodecList
import android.net.Uri
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.core.net.toUri
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.EmbyReports
import com.ari1008.tribune.data.LyricLine
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.PlaybackReport
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Song
import com.ari1008.tribune.data.SongStream
import com.ari1008.tribune.data.SoundFormats
import com.ari1008.tribune.data.TICKS_PER_MS
import com.ari1008.tribune.player.SoundDecoders
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.pow
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

enum class Repeat(val mode: Int) { OFF(Player.REPEAT_MODE_OFF), ALL(Player.REPEAT_MODE_ALL), ONE(Player.REPEAT_MODE_ONE) }

/** The music that plays while the person goes on to something else, in the app or out of it. [MusicService] keeps it alive. */
@OptIn(UnstableApi::class)
class MusicPlayer(private val app: TribuneApp, private val scope: CoroutineScope) : Player.Listener {
    var queue by mutableStateOf(SongQueue()); private set
    val song: Song? get() = queue.current?.song
    var isPlaying by mutableStateOf(false); private set
    var isWaiting by mutableStateOf(false); private set
    var positionMs by mutableLongStateOf(0L); private set
    var durationMs by mutableLongStateOf(0L); private set
    var repeat by mutableStateOf(Repeat.OFF); private set
    var error by mutableStateOf<Throwable?>(null); private set
    /** Of [song]. Null while they are asked for, empty when there are none. */
    var lyrics by mutableStateOf<List<LyricLine>?>(null); private set

    private val saved = app.getSharedPreferences("music", Context.MODE_PRIVATE)
    /** Every song at the same loudness, where the server measured it. */
    var isLevelled by mutableStateOf(saved.getBoolean("levelled", false)); private set
    fun level(on: Boolean) { isLevelled = on; saved.edit { putBoolean("levelled", on) }; loudness() }

    /** Null until something plays, and once it is stopped. */
    @Volatile internal var player: ExoPlayer? = null; private set
    /** How long a song is heard with the one after it. 0 for never. */
    var fadeSeconds by mutableIntStateOf(saved.getInt("fade", 0)); private set
    fun fade(seconds: Int) { fadeSeconds = seconds; saved.edit { putInt("fade", seconds) }; dropStandby(); if (seconds == 0) endFade() }
    private class Standby(val player: ExoPlayer, val key: Int)
    /** The next song, ready to rise. It becomes [player], and the old one only plays its last seconds. */
    @Volatile private var standby: Standby? = null
    private var leaving: ExoPlayer? = null
    private var mixing: Job? = null
    /** Could not be made ready ahead: it comes the usual way. */
    @Volatile private var notReady: Int? = null
    /** Whose songs these are: the person may sign in elsewhere meanwhile. */
    var server: MediaServer? = null; private set
    private val reporters = HashMap<MediaServer, EmbyReports>()
    /** To the server of the song, as the queue may hold those of several. */
    private val reports: EmbyReports? get() = (told ?: queue.current)?.let { playing -> server?.of(playing.song.id)?.let { reporters.getOrPut(it) { EmbyReports(app.background, it) } } }
    private var clock: Job? = null
    private var words: Job? = null
    private var wordsOf: String? = null
    private val streams = ConcurrentHashMap<Int, SongStream>()
    /** The device turned out not to read these files. */
    private val converted = ConcurrentHashMap.newKeySet<String>()
    /** What the server was told is playing. */
    private var told: Queued? = null

    private val formats by lazy {
        fun reads(mime: String) = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { info -> !info.isEncoder && info.supportedTypes.any { it.equals(mime, true) } } || SoundDecoders.decodes(mime)
        SoundFormats(
            listOf("mp3", "aac", "m4a", "mp4", "flac", "wav", "ogg", "oga", "opus", "mka", "webma"),
            listOfNotNull("mp3", "aac", "flac", "vorbis", "opus", "pcm", "alac".takeIf { reads("audio/alac") }, "ac3".takeIf { reads("audio/ac3") }, "eac3".takeIf { reads("audio/eac3") }),
        )
    }

    // What the person asks

    fun play(songs: List<Song>, at: Int = 0, shuffled: Boolean = false) {
        val server = app.server.value ?: return
        if (songs.isEmpty()) return
        leave(false)
        this.server = server
        reporters.clear()
        start(if (shuffled) SongQueue.startShuffled(songs) else SongQueue.start(songs, at))
    }

    private fun start(first: SongQueue) {
        dropStandby(); endFade()
        val player = player ?: make()
        queue = first; error = null
        streams.clear(); converted.clear()
        player.setMediaItems(first.songs.map(::item), first.index, 0)
        player.repeatMode = repeat.mode
        player.prepare()
        player.play()
        begun()
        MusicService.follow(app, true)
    }

    /** Puts songs after the one that plays, or at the end. With nothing playing, they play. */
    fun add(songs: List<Song>, next: Boolean) { if (player == null || app.server.value !== server) play(songs) else change(queue.add(songs, next)) }
    fun remove(key: Int) = change(queue.remove(key))
    fun move(key: Int, by: Int) = change(queue.move(key, by))
    fun shuffle() = change(if (queue.isShuffled) queue.inOrder() else queue.shuffled())
    fun cycleRepeat() { repeat = Repeat.entries[(repeat.ordinal + 1) % Repeat.entries.size]; player?.repeatMode = repeat.mode; dropStandby() }

    fun toggle() {
        val player = player ?: return
        when {
            error != null -> retry()
            player.playbackState == Player.STATE_ENDED -> { player.seekTo(0, 0); player.play() }
            player.playWhenReady -> player.pause()
            else -> player.play()
        }
    }
    /** For something else that is about to be heard. */
    fun pause() { player?.pause() }
    fun retry() { error = null; player?.run { prepare(); play() } }
    fun next() { player?.run { seekToNext(); if (error != null) retry() } }
    fun previous() { player?.run { seekToPrevious(); if (error != null) retry() } }
    fun jump(key: Int) { val place = queue.songs.indexOfFirst { it.key == key }; if (place >= 0) player?.run { seekTo(place, 0); play(); if (error != null) retry() } }
    fun seekTo(ms: Long) { endFade(); player?.seekTo(ms.coerceIn(0, durationMs.coerceAtLeast(0))); positionMs = ms; tell() }

    /** Shown at once, put back if the server refuses. */
    fun like(song: Song, onDone: (Boolean) -> Unit = {}) {
        val server = app.server.value ?: return
        val liked = song.copy(favorite = !song.favorite)
        queue = queue.edit(liked)
        scope.launch {
            try { server.setFavorite(song.id, liked.favorite); onDone(true) } catch (e: CancellationException) { throw e } catch (_: Exception) { queue = queue.edit(song); onDone(false) }
        }
    }

    /** The end of it: the bar goes away, and the notification with it. */
    fun stop() = leave(true)

    private fun leave(closes: Boolean) {
        ended(positionMs)
        queue = SongQueue(); isPlaying = false; isWaiting = false; positionMs = 0; durationMs = 0; error = null; lyrics = null; wordsOf = null
        words?.cancel()
        dropStandby(); endFade()
        if (!closes) return
        clock?.cancel(); clock = null
        MusicService.follow(app, false)
        player?.release()
        player = null; server = null; reporters.clear()
    }

    fun askLyrics() {
        val song = song ?: return
        if (wordsOf == song.id) return
        wordsOf = song.id; lyrics = null
        words?.cancel()
        words = scope.launch { lyrics = runCatching { server?.music?.lyrics(song.id) }.getOrNull().orEmpty() }
    }

    // The work

    private fun make(): ExoPlayer = build().also { player ->
        this.player = player
        player.setAudioAttributes(SOUND, true)
        player.addListener(this)
        clock = scope.launch {
            while (true) {
                if (player().isPlaying) { positionMs = player().currentPosition; report()?.let { reports?.tick(it) } }
                // Also when it waits at the end of a song: the next one is late, and only the other player reads it.
                if (player().playWhenReady) crossfade()
                delay(if (standby == null) 400 else 50)
            }
        }
    }
    private fun player() = player!!

    /** Takes no sound from the others until it is the one that plays. */
    private fun build(): ExoPlayer {
        lateinit var built: ExoPlayer
        val net = DefaultDataSource.Factory(app, OkHttpDataSource.Factory { app.http.newCall(it) })
        val hls = HlsMediaSource.Factory(net)
        val files = ProgressiveMediaSource.Factory(net)
        return ExoPlayer.Builder(app, SoundDecoders.renderers(app)).setMediaSourceFactory(SongSource.Factory { item ->
            waitForTurn(built, item.mediaId.toInt())
            val stream = open(item)
            val real = item.buildUpon().setUri(stream.url).build()
            if (stream.isConverted) hls.createMediaSource(real) else files.createMediaSource(real)
        })
            .setAudioAttributes(SOUND, false).setHandleAudioBecomingNoisy(true).setWakeMode(C.WAKE_MODE_NETWORK).build().also { built = it }
    }

    // From one song into the next

    /** With a fade, the next song is read by the other player: this one must not read it too. */
    private suspend fun waitForTurn(of: ExoPlayer, key: Int) {
        while (fadeSeconds > 0 && repeat != Repeat.ONE && key != notReady && key != (if (of === player) queue.current?.key else standby?.key)) delay(100)
    }

    private fun dropStandby() { standby?.player?.release(); standby = null }

    /** Called again and again while a song plays. */
    private fun crossfade() {
        val player = player ?: return
        val next = player.nextMediaItemIndex.takeIf { fadeSeconds > 0 && repeat != Repeat.ONE && it != C.INDEX_UNSET }?.let { queue.songs.getOrNull(it) }?.takeIf { it.key != queue.current?.key && it.key != notReady }
        val ready = standby
        if (ready != null && ready.key != next?.key) return dropStandby()
        val length = player.duration
        if (next == null || leaving != null) return
        if (length == C.TIME_UNSET) { if (player.playbackState == Player.STATE_READY) notReady = next.key; return }
        val left = length - player.currentPosition
        if (ready == null) {
            if (left > fadeSeconds * 1000L + Crossfade.LEAD_MS) return
            val new = build()
            standby = Standby(new, next.key)
            new.volume = 0f
            new.repeatMode = repeat.mode
            new.setMediaItems(queue.songs.map(::item), queue.songs.indexOf(next), 0)
            new.prepare()
        } else if (ready.player.playerError != null) { notReady = ready.key; dropStandby() }
        else if (ready.player.playbackState == Player.STATE_READY) {
            val nextLength = ready.player.duration.takeIf { it != C.TIME_UNSET } ?: next.song.durationMs
            if (left <= Crossfade.overlapMs(fadeSeconds, length, nextLength)) cross(player, ready, left.coerceAtLeast(1))
        }
    }

    private fun cross(old: ExoPlayer, next: Standby, lengthMs: Long) {
        val oldVolume = old.volume
        ended(durationMs)
        old.removeListener(this)
        // Two that ask for the sound would silence each other.
        old.setAudioAttributes(SOUND, false)
        old.repeatMode = Player.REPEAT_MODE_OFF
        old.removeMediaItems(old.currentMediaItemIndex + 1, old.mediaItemCount)
        leaving = old
        val new = next.player
        player = new
        standby = null
        queue = queue.at(next.key)
        new.addListener(this)
        new.setAudioAttributes(SOUND, true)
        new.play()
        begun()
        heard()
        MusicService.follow(new)
        mixing = scope.launch {
            // By the new song's own time: while it waits for the network, the old one stays as loud as it was.
            while (new.playWhenReady && old.playbackState == Player.STATE_READY && new.currentPosition < lengthMs) {
                val (down, up) = Crossfade.volumes(new.currentPosition.toFloat() / lengthMs)
                old.volume = oldVolume * down
                new.volume = volume() * up
                delay(25)
            }
            mixing = null
            endFade()
        }
    }

    private fun endFade() {
        mixing?.cancel(); mixing = null
        leaving?.release() ?: return
        leaving = null
        loudness()
    }

    private fun item(queued: Queued): MediaItem = MediaItem.Builder().setMediaId("${queued.key}")
        .setUri(Uri.Builder().scheme("song").authority("song").appendPath(queued.song.id).build())
        .setMediaMetadata(MediaMetadata.Builder().setTitle(queued.song.name).setArtist(queued.song.artist).setAlbumTitle(queued.song.album).setArtworkUri(queued.song.picture?.sized(480)?.toUri()).setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC).setIsPlayable(true).setIsBrowsable(false).build())
        .build()

    /** The file kept on the device, or what the server says. */
    private suspend fun open(item: MediaItem): SongStream {
        val id = item.localConfiguration!!.uri.lastPathSegment!!
        val server = server ?: throw ServerError.Unreachable()
        val kept = app.downloads.ready(server.of(id).owner, id)?.let { d -> app.downloads.file(d)?.let { SongStream(it.toUri().toString(), false, d.sourceId, UUID.randomUUID().toString()) } }
        val stream = if (kept != null && id !in converted) kept else server.music.stream(id, formats, convert = id in converted)
        return stream.also { streams[item.mediaId.toInt()] = it; scope.launch { loudness() } }
    }

    /** Makes the player's list like [new], without touching what plays. */
    private fun change(new: SongQueue) {
        val player = player ?: return
        val old = queue
        queue = new
        if (old.songs.map { it.key } == new.songs.map { it.key }) return
        dropStandby()
        val before = new.songs.take(new.index); val after = new.upcoming
        if (old.songs.take(old.index).map { it.key } != before.map { it.key }) { player.removeMediaItems(0, old.index); player.addMediaItems(0, before.map(::item)) }
        // The next song may already be on its way: it is kept when it is still the next.
        val same = old.upcoming.zip(after).takeWhile { (a, b) -> a.key == b.key }.size
        val from = new.index + 1 + same
        if (from < player.mediaItemCount) player.removeMediaItems(from, player.mediaItemCount)
        player.addMediaItems(after.drop(same).map(::item))
    }

    private fun loudness() { if (leaving == null) player?.volume = volume() }
    private fun volume(): Float {
        val gain = queue.current?.let { streams[it.key]?.gain }?.takeIf { isLevelled } ?: 0.0
        // Louder than the file is not possible without spoiling it.
        return 10.0.pow(gain / 20).toFloat().coerceIn(0f, 1f)
    }

    private fun begun() {
        val song = song ?: return
        positionMs = 0; durationMs = song.durationMs
        lyrics = null; wordsOf = null
        loudness()
    }

    private fun report(at: Long = positionMs): PlaybackReport? {
        val playing = told ?: queue.current ?: return null
        val stream = streams[playing.key] ?: return null
        return PlaybackReport(playing.song.id, stream.sourceId, stream.session, at * TICKS_PER_MS, isPaused = !isPlaying, playMethod = if (stream.isConverted) "Transcode" else "DirectPlay")
    }
    private fun tell() { if (told != null) report()?.let { reports?.now(it) } }
    private fun ended(at: Long) {
        val stream = told?.let { streams[it.key] }
        if (told != null) reports?.stop(report(at), stream?.session?.takeIf { stream.isConverted }, tellsPages = false)
        told = null
    }

    override fun onMediaItemTransition(item: MediaItem?, reason: Int) {
        val key = item?.mediaId?.toIntOrNull() ?: return
        if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED && key == queue.current?.key) return
        dropStandby(); endFade(); notReady = null
        ended(if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO || reason == Player.MEDIA_ITEM_TRANSITION_REASON_REPEAT) durationMs else positionMs)
        // Said again under a new session, or the server would count it once.
        if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_REPEAT) streams[key]?.let { streams[key] = SongStream(it.url, it.isConverted, it.sourceId, UUID.randomUUID().toString(), it.gain) }
        queue = queue.at(key)
        begun()
        heard()
    }

    private fun heard() {
        val player = player ?: return
        if (player.playbackState != Player.STATE_READY || told != null) return
        player.duration.takeIf { it != C.TIME_UNSET && it > 0 }?.let { durationMs = it }
        told = queue.current
        report()?.let { reports?.start(it) } ?: run { told = null }
    }

    override fun onPlaybackStateChanged(state: Int) {
        isWaiting = state == Player.STATE_BUFFERING
        if (state == Player.STATE_READY) heard()
        if (state == Player.STATE_ENDED) { positionMs = durationMs; ended(durationMs) }
    }
    override fun onIsPlayingChanged(isPlaying: Boolean) { this.isPlaying = isPlaying; tell() }

    override fun onPlayerError(problem: PlaybackException) {
        val key = queue.current
        val stream = key?.let { streams[it.key] }
        val cause = (problem.cause as? SongError)?.cause
        // A file this device cannot read after all: the server makes one it can.
        if (key != null && stream != null && !stream.isConverted && problem.errorCode in PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED..PlaybackException.ERROR_CODE_AUDIO_TRACK_OFFLOAD_WRITE_FAILED && converted.add(key.song.id)) {
            player?.prepare()
            return
        }
        // One song gone from the server does not stop the others.
        if ((cause is ServerError.NotFound || cause is ServerError.NotPlayable) && player?.hasNextMediaItem() == true && repeat != Repeat.ONE) { player?.run { seekToNextMediaItem(); prepare() }; return }
        error = cause ?: ServerError.Unreachable()
    }

    private companion object { val SOUND: AudioAttributes = AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build() }
}
