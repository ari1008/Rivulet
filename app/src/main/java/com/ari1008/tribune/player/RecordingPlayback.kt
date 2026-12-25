// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.ts.DefaultTsPayloadReaderFactory
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.films.WatchRules
import com.ari1008.tribune.recording.DispatcharrError
import java.io.File
import java.io.InterruptedIOException
import java.io.RandomAccessFile

/** Names a recording where a title's id is expected: one of this device, or one still on Dispatcharr. */
object RecordedId {
    private const val HERE = "rec:"
    private const val SERVER = "dvr:"
    fun here(id: String) = "$HERE$id"
    fun server(id: Int) = "$SERVER$id"
    fun isOne(id: String) = id.startsWith(HERE) || id.startsWith(SERVER)
    fun hereId(id: String): String? = id.takeIf { it.startsWith(HERE) }?.removePrefix(HERE)
    fun serverNumber(id: String): Int? = id.takeIf { it.startsWith(SERVER) }?.removePrefix(SERVER)?.toIntOrNull()
}

/** Plays a recording, from this device or from Dispatcharr's disk. Neither takes the subscription's stream. */
@OptIn(UnstableApi::class)
class RecordingPlayback(context: Context, app: TribuneApp) : FilePlayback(context, app, DefaultMediaSourceFactory(
    DefaultDataSource.Factory(context, OkHttpDataSource.Factory { app.http.newCall(it) }),
    DefaultExtractorsFactory().setTsExtractorFlags(DefaultTsPayloadReaderFactory.FLAG_ALLOW_NON_IDR_KEYFRAMES),
)) {
    private val places = context.getSharedPreferences("recorded", Context.MODE_PRIVATE)
    private var lastKept = 0L

    /** What its page opens on, or null once the recording is gone. */
    fun title(id: String): Title? {
        RecordedId.hereId(id)?.let { own -> app.recordings.all.value.firstOrNull { it.id == own }?.let { return Title(id, Kind.VIDEO, it.title, seriesName = it.channel.name, positionMs = places.getLong(id, 0)) } }
        val number = RecordedId.serverNumber(id) ?: return null
        return app.dispatcharr.state.value.recordings.firstOrNull { it.id == number }?.let { Title(id, Kind.VIDEO, it.title.ifEmpty { it.channelName.orEmpty() }, seriesName = it.channelName, positionMs = places.getLong(id, 0)) }
    }

    override fun owner(title: Title): String? = null

    override fun open(title: Title, versionId: String?, atMs: Long?) { begin(title); load(atMs ?: title.positionMs) }
    override fun retry() = load(positionMs)

    private fun load(startMs: Long) {
        val playing = title ?: return
        error = null; isWaiting = true; positionMs = startMs
        val more = MediaMetadata.Builder().setTitle(playing.name).setArtist(playing.seriesName).build()
        val own = RecordedId.hereId(playing.id)
        if (own != null) {
            val file = app.recordings.all.value.firstOrNull { it.id == own }?.let(app.recordings::file)?.takeIf(File::exists)
            if (file == null) { error = ServerError.NotFound(); isWaiting = false; return }
            return play(MediaItem.Builder().setUri(Uri.fromFile(file)).setMediaMetadata(more).build(), startMs)
        }
        val request = RecordedId.serverNumber(playing.id)?.let { app.dispatcharr.client()?.file(it)?.build() }
        if (request == null) { error = DispatcharrError.KeyRefused(); isWaiting = false; return }
        val files = OkHttpDataSource.Factory { app.http.newCall(it) }.setDefaultRequestProperties(request.headers.toMap())
        play(DefaultMediaSourceFactory(files).createMediaSource(MediaItem.Builder().setUri(request.url.toString()).setMediaMetadata(more).build()), startMs)
    }

    override fun onPlayerError(error: PlaybackException) {
        keep()
        this.error = when (error.errorCode) {
            in 2000..2999 -> if (RecordedId.serverNumber(title?.id.orEmpty()) != null) DispatcharrError.Unreachable() else ServerError.NotFound()
            else -> ServerError.NotPlayable()
        }
        isWaiting = false
    }

    override fun tick() {
        // A jump would only empty the decoder, which stays stuck: it takes a new one.
        if (pictures.isFrozen(player.picturesSoFar(), System.currentTimeMillis())) { player.stop(); player.prepare() }
        if (player.isPlaying && System.currentTimeMillis() - lastKept > 10_000) keep()
    }
    override fun moved() = keep()

    private fun keep() {
        val id = title?.id ?: return
        if (durationMs <= 0 || isWaiting) return
        lastKept = System.currentTimeMillis()
        places.edit().apply { if (WatchRules.isFinished(positionMs, durationMs)) remove(id) else putLong(id, positionMs) }.apply()
    }

    override fun ended() { title?.id?.let { places.edit().remove(it).apply() } }
    override fun close() { if (!finished) keep(); player.stop(); player.clearMediaItems() }
}

/** The file of a recording still being written, read from close to its end and followed as it grows: the channel, with its stream opened once. */
@OptIn(UnstableApi::class)
class GrowingFile(private val file: File, private val isGrowing: () -> Boolean) : BaseDataSource(false) {
    private var from = -1L
    private var open: RandomAccessFile? = null
    private var address: Uri? = null

    override fun open(dataSpec: DataSpec): Long {
        address = dataSpec.uri
        transferInitializing(dataSpec)
        // The player starts before the recorder has its first bytes.
        while (file.length() == 0L && isGrowing()) nap()
        val opened = RandomAccessFile(file, "r").also { open = it }
        // Only a transport stream can be joined midway.
        if (from < 0) from = if (opened.length() > 0 && opened.read() == 0x47) (opened.length() - BEHIND).coerceAtLeast(0) / PACKET * PACKET else 0
        opened.seek(from + dataSpec.position)
        transferStarted(dataSpec)
        return C.LENGTH_UNSET.toLong()
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        while (true) {
            val read = open?.read(buffer, offset, length) ?: return C.RESULT_END_OF_INPUT
            if (read > 0) { bytesTransferred(read); return read }
            if (!isGrowing()) return C.RESULT_END_OF_INPUT
            nap()
        }
    }

    private fun nap() { try { Thread.sleep(100) } catch (_: InterruptedException) { Thread.currentThread().interrupt(); throw InterruptedIOException() } }
    override fun getUri(): Uri? = address
    override fun close() { if (open != null) { open?.close(); open = null; transferEnded() } }

    class Factory(private val file: File, private val isGrowing: () -> Boolean) : DataSource.Factory { override fun createDataSource() = GrowingFile(file, isGrowing) }
    private companion object { const val PACKET = 188L; const val BEHIND = 3_000_000L }
}
