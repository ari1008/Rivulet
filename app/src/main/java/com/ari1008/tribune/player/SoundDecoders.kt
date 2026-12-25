// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.decoder.ffmpeg.FfmpegLibrary
import androidx.media3.exoplayer.DefaultRenderersFactory

/**
 * Many phones cannot decode Dolby, DTS or MPEG layer II, which most channels and films carry: Tribune brings its own
 * decoders (`native/sound`). The device's come first, since they spare the battery and can feed an amplifier.
 */
@OptIn(UnstableApi::class)
object SoundDecoders {
    fun decodes(mime: String): Boolean = FfmpegLibrary.supportsFormat(mime)
    fun renderers(context: Context): DefaultRenderersFactory = DefaultRenderersFactory(context).setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
}
