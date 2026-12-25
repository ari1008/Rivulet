// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.downloads.Download
import com.ari1008.tribune.subtitles.MovieHash
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Plays a title kept on this device, with or without a network. */
@OptIn(UnstableApi::class)
class DownloadPlayback(context: Context, app: TribuneApp, private val owner: String) :
    FilePlayback(context, app, DefaultMediaSourceFactory(DefaultDataSource.Factory(context))) {
    private var download: Download? = null
    private var lastKept = 0L
    /** Nothing was seen yet: a file that never opened must not lose where it was left. */
    private var hasPlayed = false

    override fun open(title: Title, versionId: String?, fromStart: Boolean) {
        close()
        begin(title)
        val ready = app.downloads.ready(owner, title.id)
        download = ready
        if (ready == null) { error = ServerError.NotFound(); isWaiting = false; return }
        skips = ready.skips
        next = app.downloads.next(ready)?.title
        // The one that follows may only be on the server.
        if (next == null) scope.launch { next = app.server.value?.let { server -> runCatching { app.source(server, title.id).after(title) }.getOrNull() } }
        beside.also(ready.subtitles.map { BesideFile(it.file, app.downloads.side(it), it.name, it.language) })
        load(if (fromStart) 0 else title.positionMs)
    }

    override val versionId get() = download?.sourceId
    override fun owner(title: Title) = owner
    override suspend fun fileHash(title: Title) = withContext(Dispatchers.IO) { download?.takeIf { !it.isPanel }?.let(app.downloads::file)?.let(MovieHash::of) }

    override fun playNext() {
        val following = next ?: return
        if (app.downloads.ready(owner, following.id) != null) super.playNext() else { close(); handOver = following }
    }

    override fun retry() = load(positionMs)

    private fun load(startMs: Long) {
        val file = download?.let(app.downloads::file) ?: return
        val playing = title ?: return
        error = null; isWaiting = true; positionMs = startMs
        val about = MediaMetadata.Builder().setTitle(playing.name).setArtist(playing.seriesName).setArtworkUri((playing.still ?: playing.poster)?.sized(640)?.let(Uri::parse)).build()
        play(MediaItem.Builder().setUri(Uri.fromFile(file)).setMediaMetadata(about).build(), startMs)
    }

    override fun onPlayerError(error: PlaybackException) {
        keep()
        this.error = if (error.errorCode in 3000..4999) ServerError.NotPlayable() else error
        isWaiting = false
    }

    override fun ready() { hasPlayed = true }
    override fun tick() { if (player.isPlaying && System.currentTimeMillis() - lastKept >= KEEP_EVERY_MS) keep() }
    override fun moved() { if (!player.playWhenReady) keep() }

    private fun keep(isOver: Boolean = false) {
        val seen = download ?: return
        if (!hasPlayed) return
        lastKept = System.currentTimeMillis()
        app.downloads.watched(seen, positionMs, durationMs, isOver)
    }

    override fun close() {
        // The file must be let go before a watched one can be deleted.
        player.stop()
        player.clearMediaItems()
        keep(isOver = true)
        hasPlayed = false
        download = null
    }

    private companion object { const val KEEP_EVERY_MS = 10_000L }
}
