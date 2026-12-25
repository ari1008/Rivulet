// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import android.content.Context
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.ts.DefaultTsPayloadReaderFactory
import androidx.media3.session.MediaSession
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import com.ari1008.tribune.player.PictureWatch
import com.ari1008.tribune.player.picturesSoFar
import okhttp3.OkHttpClient

/**
 * Plays one channel at a time. Many subscriptions allow a single stream, so the one on screen is always closed before
 * another is opened, and a panel that has not noticed yet is asked again after a moment.
 */
@OptIn(UnstableApi::class)
class LivePlayback(private val context: Context, private val source: LiveSource?, private val http: OkHttpClient, private val line: SubscriptionLine,
    /** The file this channel is being recorded to, which is then played instead of its stream. */
    private val recorded: (Channel) -> DataSource.Factory? = { null },
) : Player.Listener {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val player: ExoPlayer = ExoPlayer.Builder(context)
        .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
        .setHandleAudioBecomingNoisy(true)
        .setLoadControl(DefaultLoadControl.Builder().setBufferDurationsMs(15_000, 30_000, 1_000, 2_500).build())
        .build()
    private val session = MediaSession.Builder(context, player).setId("tribune-live-${System.nanoTime()}").build()

    var channel by mutableStateOf<Channel?>(null); private set
    var isWaiting by mutableStateOf(true); private set
    var size by mutableStateOf(VideoSize.UNKNOWN); private set
    var isPlaying by mutableStateOf(false); private set
    var failed by mutableStateOf(false); private set
    /** The device has no decoder for the channel's sound. */
    var isSilent by mutableStateOf(false); private set

    private var tries = 0
    private var asHls = false
    /** For the rare streams that never mark where a picture ends. Not for all: some decoders freeze on what it gives them. */
    private var findsPictures = false
    private var hasPicture = false
    @Volatile private var received = 0L
    private var again: Job? = null
    private var watch: Job? = null
    private val counter = object : TransferListener {
        override fun onTransferInitializing(source: DataSource, spec: DataSpec, isNetwork: Boolean) = Unit
        override fun onTransferStart(source: DataSource, spec: DataSpec, isNetwork: Boolean) = Unit
        override fun onBytesTransferred(source: DataSource, spec: DataSpec, isNetwork: Boolean, bytes: Int) { received += bytes }
        override fun onTransferEnd(source: DataSource, spec: DataSpec, isNetwork: Boolean) = Unit
    }

    init {
        player.addListener(this)
        val pictures = PictureWatch()
        scope.launch { while (true) { delay(1_000); if (pictures.isFrozen(player.picturesSoFar(), System.currentTimeMillis())) start() } }
    }

    fun play(channel: Channel) {
        if (this.channel?.id == channel.id && !failed && player.playbackState != Player.STATE_IDLE) return
        this.channel = channel
        tries = 0; asHls = false; findsPictures = false
        start()
    }

    fun retry() { tries = 0; start() }

    private fun start() {
        val channel = channel ?: return
        val file = recorded(channel)
        val address = if (file != null) "file:///recording" else channel.url ?: source?.stream(channel.id.removePrefix("xc"))
        again?.cancel(); watch?.cancel()
        player.stop()
        hasPicture = false; received = 0
        failed = address == null; isSilent = false; isWaiting = address != null
        if (address == null) return
        // The recorder has the stream already.
        if (file == null) line.take(this) else line.release(this)
        val network = OkHttpDataSource.Factory { http.newCall(it) }.setUserAgent(LiveTv.USER_AGENT).setDefaultRequestProperties(channel.headers).setTransferListener(counter)
        // Many streams never mark a picture as a clean start: without the flag they stay black.
        val readers = DefaultExtractorsFactory().setTsExtractorFlags(DefaultTsPayloadReaderFactory.FLAG_ALLOW_NON_IDR_KEYFRAMES or if (findsPictures) DefaultTsPayloadReaderFactory.FLAG_DETECT_ACCESS_UNITS else 0)
        val item = MediaItem.Builder().setUri(address).apply { if (asHls || address.substringBefore('?').endsWith(".m3u8", true)) setMimeType(MimeTypes.APPLICATION_M3U8) }.build()
        player.setMediaSource(DefaultMediaSourceFactory(file ?: network, readers).createMediaSource(item))
        player.prepare()
        player.playWhenReady = true
        watch = scope.launch {
            delay(8_000)
            val radio = player.playbackState == Player.STATE_READY && !player.currentTracks.containsType(C.TRACK_TYPE_VIDEO)
            if (!hasPicture && !radio && !findsPictures && received > 2_000_000) { findsPictures = true; start() }
        }
    }

    override fun onRenderedFirstFrame() { hasPicture = true }

    override fun onPlaybackStateChanged(state: Int) {
        when (state) {
            Player.STATE_READY -> { isWaiting = false; tries = 0 }
            Player.STATE_BUFFERING -> isWaiting = true
            // A live channel has no end: the panel closed the stream.
            Player.STATE_ENDED -> later()
        }
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) { if (videoSize.width > 0) size = videoSize }

    override fun onIsPlayingChanged(isPlaying: Boolean) { this.isPlaying = isPlaying }

    override fun onPlayerError(error: PlaybackException) {
        when (error.errorCode) {
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED -> if (asHls) later() else { asHls = true; start() }
            // Too slow for too long: back to now.
            PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW -> { player.seekToDefaultPosition(); player.prepare() }
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED, PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES -> { failed = true; isWaiting = false }
            else -> later()
        }
    }

    private fun later() {
        val wait = WAITS_MS.getOrNull(tries++)
        if (wait == null) { failed = true; isWaiting = false; player.stop(); line.release(this); return }
        isWaiting = true
        again?.cancel()
        again = scope.launch { delay(wait); start() }
    }

    override fun onTracksChanged(tracks: Tracks) {
        val sound = tracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }
        isSilent = sound.isNotEmpty() && sound.none { it.isSupported }
    }

    /** Gives the subscription's stream back, as when the app leaves the screen. */
    fun stop() { again?.cancel(); watch?.cancel(); player.stop(); line.release(this) }

    fun release() {
        scope.cancel()
        line.release(this)
        session.release()
        player.release()
    }

    private companion object { val WAITS_MS = listOf(1_000L, 2_000L, 4_000L, 8_000L, 12_000L) }
}
