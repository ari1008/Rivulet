// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer

/** Some decoders stop for good on a picture broken by a drop in the stream, and the sound goes on alone. Nothing reports it. */
class PictureWatch(private val limitMs: Long = 6_000, private val restMs: Long = 20_000) {
    private var count = -1
    private var movedAt = 0L
    private var toldAt = Long.MIN_VALUE / 2

    /** [pictures] is how many were shown so far, or null when none is expected. True once for each freeze. */
    fun isFrozen(pictures: Int?, now: Long): Boolean {
        if (pictures == null || pictures == 0 || pictures != count) { count = pictures ?: -1; movedAt = now; return false }
        if (now - movedAt < limitMs || now - toldAt < restMs) return false
        toldAt = now; movedAt = now
        return true
    }
}

/** Skipped ones count too: with nowhere to show them, the decoder still works. */
@OptIn(UnstableApi::class)
fun ExoPlayer.picturesSoFar(): Int? = if (!isPlaying || videoFormat == null) null else videoDecoderCounters?.let { it.renderedOutputBufferCount + it.skippedOutputBufferCount + it.droppedBufferCount }
