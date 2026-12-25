// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.music

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** One song rises while the one before it dies away. The players are in [MusicPlayer]. */
object Crossfade {
    /** What the person chooses from, in seconds. */
    val CHOICES = listOf(0, 2, 5, 8, 12)
    /** How long before the fade the next song is made ready. */
    const val LEAD_MS = 15_000L

    /** How long the two are heard together. A very short song keeps room for its beginning and its end. */
    fun overlapMs(seconds: Int, currentMs: Long, nextMs: Long): Long =
        if (currentMs <= 0 || nextMs <= 0) 0 else minOf(seconds * 1000L, currentMs / 2, nextMs / 2)

    /** The volumes of the old one and of the new one: their powers add up, so nothing dips halfway. */
    fun volumes(fraction: Float): Pair<Float, Float> {
        val angle = fraction.coerceIn(0f, 1f) * PI / 2
        return cos(angle).toFloat() to sin(angle).toFloat()
    }
}
