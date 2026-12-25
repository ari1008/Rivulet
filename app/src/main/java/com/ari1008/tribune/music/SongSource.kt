// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.music

import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Timeline
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.TransferListener
import androidx.media3.exoplayer.drm.DrmSessionManagerProvider
import androidx.media3.exoplayer.source.CompositeMediaSource
import androidx.media3.exoplayer.source.MediaPeriod
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.upstream.Allocator
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.android.asCoroutineDispatcher
import kotlinx.coroutines.launch

/** Why a song could not be opened, carried through the player. */
class SongError(cause: Throwable) : IOException(cause)

/**
 * A song whose address is only asked for when its turn comes: the player can then hold a queue of a thousand songs, join them
 * without a gap, and never keep an address, which would go stale.
 */
@OptIn(UnstableApi::class)
class SongSource(private val item: MediaItem, private val open: suspend (MediaItem) -> MediaSource) : CompositeMediaSource<Int>() {
    private var opening: Job? = null
    private var opened: MediaSource? = null
    private var error: SongError? = null

    override fun prepareSourceInternal(listener: TransferListener?) {
        super.prepareSourceInternal(listener)
        error = null
        opening = CoroutineScope(Handler(Looper.myLooper()!!).asCoroutineDispatcher()).launch {
            try { prepareChildSource(0, open(item).also { opened = it }) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = SongError(e) }
        }
    }
    override fun maybeThrowSourceInfoRefreshError() { error?.let { throw it }; super.maybeThrowSourceInfoRefreshError() }
    override fun onChildSourceInfoRefreshed(id: Int, source: MediaSource, timeline: Timeline) = refreshSourceInfo(timeline)
    override fun getMediaItem() = item
    override fun createPeriod(id: MediaSource.MediaPeriodId, allocator: Allocator, startPositionUs: Long): MediaPeriod = opened!!.createPeriod(id, allocator, startPositionUs)
    override fun releasePeriod(period: MediaPeriod) { opened?.releasePeriod(period) }
    override fun releaseSourceInternal() { opening?.cancel(); super.releaseSourceInternal(); opened = null }

    class Factory(private val open: suspend (MediaItem) -> MediaSource) : MediaSource.Factory {
        override fun createMediaSource(item: MediaItem): MediaSource = SongSource(item, open)
        override fun getSupportedTypes() = intArrayOf(C.CONTENT_TYPE_OTHER)
        override fun setDrmSessionManagerProvider(provider: DrmSessionManagerProvider) = this
        override fun setLoadErrorHandlingPolicy(policy: LoadErrorHandlingPolicy) = this
    }
}
