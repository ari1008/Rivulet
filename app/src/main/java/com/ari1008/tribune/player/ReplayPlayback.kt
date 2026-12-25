// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.ts.DefaultTsPayloadReaderFactory
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.live.LiveError
import com.ari1008.tribune.live.LiveTv
import com.ari1008.tribune.live.Replay
import com.ari1008.tribune.live.ReplayId
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** Never says how long a file is: to learn its length, the player would read its end on a second stream, and a subscription often allows one. */
@OptIn(UnstableApi::class)
private class OneReading(private val file: DataSource) : DataSource by file {
    override fun open(dataSpec: DataSpec): Long { file.open(dataSpec); return C.LENGTH_UNSET.toLong() }
    override fun getResponseHeaders(): Map<String, List<String>> = file.responseHeaders
}

/**
 * Plays what a channel showed, from its provider's archive. An archive is served from its start only, so a jump opens it
 * again at that minute; a programme still on is opened again where the last opening stopped, until its end.
 */
@OptIn(UnstableApi::class)
class ReplayPlayback(context: Context, app: TribuneApp) : FilePlayback(context, app, DefaultMediaSourceFactory(context)) {
    private var replay: Replay? = null
    private var opening: Job? = null
    private var drops = 0
    private var asHls = false
    /** An HLS archive is a whole film for the player, which then jumps by itself. */
    private var isWhole = false

    suspend fun title(id: String): Title? {
        val asked = ReplayId.read(id) ?: return null
        app.live.open()
        app.live.state.first { it.opened }
        val found = app.live.replay(asked) ?: return null
        replay = found
        return Title(id, Kind.VIDEO, found.title, seriesName = found.channel.title, runtimeMs = found.lengthMs)
    }

    override fun owner(title: Title): String? = null
    override fun open(title: Title, versionId: String?, atMs: Long?) { begin(title); drops = 0; start(atMs ?: 0) }
    override fun retry() { drops = 0; start(positionMs) }

    private fun start(offset: Long, wait: Long = 0) {
        opening?.cancel()
        player.stop()
        error = null; isWaiting = true; positionMs = offset
        opening = scope.launch {
            delay(wait)
            val playing = replay ?: return@launch
            val (address, from) = playing.opened(offset, System.currentTimeMillis()) ?: run { error = ServerError.NotFound(); isWaiting = false; return@launch }
            isWhole = asHls || address.substringBefore('?').endsWith(".m3u8", true)
            app.line.take(this@ReplayPlayback)
            val files = OkHttpDataSource.Factory { app.http.newCall(it) }.setUserAgent(LiveTv.USER_AGENT).setDefaultRequestProperties(playing.channel.headers)
            val source = if (isWhole) files else DataSource.Factory { OneReading(files.createDataSource()) }
            val item = MediaItem.Builder().setUri(address).setMediaMetadata(MediaMetadata.Builder().setTitle(playing.title).setArtist(playing.channel.title).build())
            if (isWhole) item.setMimeType(MimeTypes.APPLICATION_M3U8)
            startsAt = from; positionMs = from
            play(DefaultMediaSourceFactory(source, DefaultExtractorsFactory().setTsExtractorFlags(DefaultTsPayloadReaderFactory.FLAG_ALLOW_NON_IDR_KEYFRAMES)).createMediaSource(item.build()), 0)
        }
    }

    override fun seekTo(ms: Long) {
        val playing = replay ?: return
        val now = System.currentTimeMillis()
        // What is still on can be seen up to a minute ago.
        val target = ms.coerceIn(0, (minOf(playing.stop, now) - playing.start - 60_000).coerceAtLeast(0))
        if (isWhole && target >= startsAt && player.duration != C.TIME_UNSET && target - startsAt < player.duration) { player.seekTo(target - startsAt); positionMs = target; return }
        drops = 0
        // Several presses in a row are one jump.
        start(playing.reopening(target, positionMs, now) ?: return, wait = 600)
    }

    override fun onPlaybackStateChanged(state: Int) {
        // The programme's own length: the player only knows this opening's.
        if (state == Player.STATE_READY) { isWaiting = false; ready(); return }
        val playing = replay
        if (state != Player.STATE_ENDED || playing == null) return super.onPlaybackStateChanged(state)
        val reached = startsAt + player.currentPosition
        if (reached >= playing.lengthMs - 60_000) return super.onPlaybackStateChanged(state)
        if (reached > startsAt + 30_000) drops = 0
        val now = System.currentTimeMillis()
        // A programme still on, seen up to what the provider kept so far: the rest is on its way.
        if (now < playing.stop && playing.start + reached > now - 90_000) start(reached, wait = 60_000) else again(reached)
    }

    /** The archive stopped before the programme's end: asked again from there, a few times. */
    private fun again(from: Long) {
        val wait = WAITS_MS.getOrNull(drops++)
        val now = System.currentTimeMillis()
        // The minute before would stop at the same place when nothing more than that minute came.
        val next = replay?.let { if (from <= startsAt + 1_000) startsAt else it.reopening(from, startsAt, now) }
        if (wait == null || next == null) { app.line.release(this); player.stop(); error = LiveError.LineBusy(); isWaiting = false; return }
        start(next, wait)
    }

    override fun onPlayerError(error: PlaybackException) {
        when (error.errorCode) {
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED -> if (!asHls) { asHls = true; return start(positionMs) } else this.error = ServerError.NotFound()
            in 1000..2999 -> return again(positionMs)
            else -> this.error = ServerError.NotPlayable()
        }
        app.line.release(this)
        isWaiting = false
    }

    /** Gives the subscription's stream back, and opens again where it was. */
    override fun leave() {
        opening?.cancel()
        player.stop()
        app.line.release(this)
        if (error == null) isWaiting = false
    }
    override fun toggle() { if (player.playbackState == Player.STATE_IDLE && opening?.isActive != true) start(positionMs) else super.toggle() }

    override fun tick() { if (!isWaiting && pictures.isFrozen(player.picturesSoFar(), System.currentTimeMillis())) start(positionMs) }
    override fun close() { opening?.cancel(); player.stop(); player.clearMediaItems(); app.line.release(this) }

    private companion object { val WAITS_MS = listOf(1_000L, 2_000L, 4_000L, 8_000L) }
}
