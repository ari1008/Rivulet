// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import android.content.Context
import android.os.Handler
import androidx.annotation.OptIn
import androidx.core.net.toUri
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.Renderer
import androidx.media3.exoplayer.RenderersFactory
import androidx.media3.exoplayer.audio.AudioRendererEventListener
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.TeeAudioProcessor
import androidx.media3.decoder.ffmpeg.FfmpegAudioRenderer
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Plays a 440 Hz note of each kind with Tribune's own decoders alone, and listens to what comes out. */
@OptIn(UnstableApi::class)
class SoundDecodersTest {
    private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test fun mpegLayer2() = hears("mp2.ts", 2)
    @Test fun dolbyDigital() = hears("ac3.ts", 6)
    @Test fun dolbyDigitalPlus() = hears("eac3.ts", 6)
    @Test fun dts() = hears("dts.mkv", 6)
    @Test fun trueHd() = hears("truehd.mkv", 6)
    @Test fun trueHdInStereo() = hears("truehd2.mkv", 2)
    @Test fun appleLossless() = hears("alac.m4a", 2)

    /** Counts how often the note crosses zero in the first channel that has it. */
    private class Ear : TeeAudioProcessor.AudioBufferSink {
        var rate = 0; var channels = 0; var crossings = 0; var frames = 0L; var loudest = 0
        private var last = 0; private var channel = 0
        override fun flush(sampleRateHz: Int, channelCount: Int, encoding: Int) { assertEquals(C.ENCODING_PCM_16BIT, encoding); rate = sampleRateHz; channels = channelCount }
        override fun handleBuffer(buffer: ByteBuffer) {
            val samples = buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
            val all = ShortArray(samples.remaining()).also(samples::get)
            if (loudest < 1000) channel = (0 until channels).maxBy { c -> (c until all.size step channels).maxOfOrNull { abs(all[it].toInt()) } ?: 0 }
            for (i in channel until all.size step channels) {
                val now = all[i].toInt()
                loudest = maxOf(loudest, abs(now))
                if (now != 0) { if (last < 0 != now < 0 && last != 0) crossings++; last = now }
                frames++
            }
        }
    }

    private fun hears(file: String, channels: Int) {
        val done = CountDownLatch(1)
        var problem: Throwable? = null
        lateinit var player: ExoPlayer
        val ear = Ear()
        val sink = DefaultAudioSink.Builder(context).setAudioProcessors(arrayOf(TeeAudioProcessor(ear))).build()
        // "asset:///" would look in the app, and the notes are in the test.
        val note = File(context.cacheDir, file).apply { outputStream().use { out -> InstrumentationRegistry.getInstrumentation().context.assets.open(file).use { it.copyTo(out) } } }
        val main = InstrumentationRegistry.getInstrumentation()
        main.runOnMainSync {
            player = ExoPlayer.Builder(context, RenderersFactory { handler: Handler, _, audio: AudioRendererEventListener, _, _ -> arrayOf<Renderer>(FfmpegAudioRenderer(handler, audio, sink)) }).build()
            player.addListener(object : Player.Listener {
                override fun onPlaybackStateChanged(state: Int) { if (state == Player.STATE_ENDED) done.countDown() }
                override fun onPlayerError(error: PlaybackException) { problem = error; done.countDown() }
            })
            player.setMediaItem(MediaItem.fromUri(note.toUri())); player.prepare(); player.play()
        }
        val ended = done.await(20, TimeUnit.SECONDS)
        main.runOnMainSync { player.release() }
        assertNull("$file: $problem", problem)
        assertTrue("$file did not end", ended)
        assertEquals(channels, ear.channels)
        assertTrue("$file is silent (${ear.loudest})", ear.loudest > 1000)
        val pitch = ear.crossings / 2.0 / (ear.frames / ear.rate.toDouble())
        assertTrue("$file sounds at $pitch Hz", pitch in 430.0..450.0)
        assertTrue("$file lasts ${ear.frames} frames", ear.frames in 130_000..150_000)
    }
}
