// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.films.IptvFilms
import com.ari1008.tribune.films.WatchRules
import com.ari1008.tribune.live.LiveError
import com.ari1008.tribune.live.LiveTv
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.io.InterruptedIOException
import java.net.SocketTimeoutException
import java.util.Locale

/**
 * A subscription often allows one stream, and its panel can take some seconds to see that the last one is over: also
 * within one film, whose index is read from its end by a second request. So a refusal is waited out here, before the
 * player hears of it: Media3 1.11 loses an MKV's tracks when it has to start that early again by itself.
 */
@OptIn(UnstableApi::class)
private class PatientSource(private val file: DataSource) : DataSource by file {
    override fun open(dataSpec: DataSpec): Long {
        for (wait in WAITS_MS) {
            try { return file.open(dataSpec) } catch (e: HttpDataSource.HttpDataSourceException) {
                val code = (e as? HttpDataSource.InvalidResponseCodeException)?.responseCode
                if (code == 404 || code == 416 || e.cause is InterruptedIOException && e.cause !is SocketTimeoutException) throw e
            }
            runCatching { file.close() }
            // Leaving the page interrupts the wait.
            try { Thread.sleep(wait) } catch (_: InterruptedException) { Thread.currentThread().interrupt(); throw InterruptedIOException() }
        }
        return file.open(dataSpec)
    }

    override fun getResponseHeaders(): Map<String, List<String>> = file.responseHeaders

    private companion object { val WAITS_MS = longArrayOf(300, 700, 1_000, 2_000, 4_000) }
}

/** Plays a film or an episode of the subscription: the file as it is, since a panel converts nothing. Where it was left stays on this device. */
@OptIn(UnstableApi::class)
class PanelPlayback(context: Context, app: TribuneApp, private val films: IptvFilms) : TitlePlayback(
    context, app,
    OkHttpDataSource.Factory { app.http.newCall(it) }.setUserAgent(LiveTv.USER_AGENT).let { files -> DefaultMediaSourceFactory(DataSource.Factory { PatientSource(files.createDataSource()) }) },
) {
    private var loading: Job? = null
    private var lastKept = 0L
    /** Nothing was seen yet: a title that never opened must not lose where it was left. */
    private var hasPlayed = false

    override fun open(title: Title, versionId: String?, fromStart: Boolean) {
        close()
        begin(title)
        load(if (fromStart) 0 else title.positionMs)
        scope.launch { next = runCatching { films.after(title) }.getOrNull() }
    }

    override fun retry() = load(positionMs)

    private fun load(startMs: Long) {
        val playing = title ?: return
        error = null; isWaiting = true; positionMs = startMs
        loading?.cancel()
        loading = scope.launch {
            try {
                val address = films.address(playing)
                val item = MediaItem.Builder().setUri(address).setMediaMetadata(
                    MediaMetadata.Builder().setTitle(playing.name).setArtist(playing.seriesName).setArtworkUri((playing.backdrop ?: playing.poster)?.sized(640)?.let(Uri::parse)).build(),
                ).build()
                player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().clearOverrides().setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
                player.setMediaItem(item, startMs)
                player.playWhenReady = true
                player.prepare()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = e; isWaiting = false
            }
        }
    }

    // Tracks: only the file itself says what it holds

    override fun onTracksChanged(tracks: Tracks) {
        if (tracks.isEmpty) return
        val sounds = tracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }
        val texts = tracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }
        audioTracks = sounds.mapIndexed { i, group -> Track(i, name(group.getTrackFormat(0))) }
        subtitles = texts.mapIndexedNotNull { i, group -> if (group.isSupported) Track(i, name(group.getTrackFormat(0))) else null }
        audioIndex = sounds.indexOfFirst { it.isSelected }.takeIf { it >= 0 }
        subtitleIndex = texts.indexOfFirst { it.isSelected }.takeIf { it >= 0 }
        isSilent = sounds.isNotEmpty() && sounds.none { it.isSupported }
        if (tracks.containsType(C.TRACK_TYPE_VIDEO) && !tracks.isTypeSupported(C.TRACK_TYPE_VIDEO, true)) {
            player.stop()
            error = ServerError.NotPlayable(); isWaiting = false
        }
    }

    private fun name(format: Format): String? {
        val language = format.language?.takeIf { it != C.LANGUAGE_UNDETERMINED }?.let { Locale.forLanguageTag(it).displayLanguage.replaceFirstChar(Char::uppercase) }
        val channels = when (format.channelCount) { 6 -> "5.1"; 8 -> "7.1"; else -> null }
        return listOfNotNull(language, format.label?.takeIf { !it.equals(language, ignoreCase = true) }, channels).joinToString(" · ").ifEmpty { null }
    }

    override fun chooseAudio(index: Int) = choose(C.TRACK_TYPE_AUDIO, index)
    override fun chooseSubtitle(index: Int?) = choose(C.TRACK_TYPE_TEXT, index)

    private fun choose(type: Int, index: Int?) {
        val group = index?.let { i -> player.currentTracks.groups.filter { it.type == type }.getOrNull(i) }
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().clearOverridesOfType(type).setTrackTypeDisabled(type, group == null)
            .apply { if (group != null) addOverride(TrackSelectionOverride(group.mediaTrackGroup, 0)) }.build()
    }

    override fun onPlayerError(error: PlaybackException) {
        keep()
        this.error = when (error.errorCode) {
            in 2000..2999 -> LiveError.LineBusy()
            in 3000..4999 -> ServerError.NotPlayable()
            else -> error
        }
        isWaiting = false
    }

    // Where it is

    override fun ready() { hasPlayed = true }
    override fun tick() { if (player.isPlaying && System.currentTimeMillis() - lastKept >= KEEP_EVERY_MS) keep() }
    override fun moved() { if (!player.playWhenReady) keep() }

    override fun ended() {
        val seen = title ?: return
        hasPlayed = false
        app.background.launch { runCatching { films.finished(seen) } }
    }

    /** In the app's own scope: the screen may already be leaving. */
    private fun keep(isOver: Boolean = false) {
        val seen = title ?: return
        if (!hasPlayed) return
        lastKept = System.currentTimeMillis()
        val (position, duration) = positionMs to durationMs
        // Someone reading the credits is still watching: it is only seen once they leave.
        if (!isOver && WatchRules.isFinished(position, duration)) return
        app.background.launch { runCatching { films.progress(seen, position, duration) } }
    }

    override fun close() {
        loading?.cancel()
        keep(isOver = true)
        hasPlayed = false
        player.stop()
        player.clearMediaItems()
    }

    /** Gives the subscription's stream back: the same one may be wanted on another device. */
    override fun leave() {
        player.pause()
        player.stop()
        if (error == null) isWaiting = false
    }

    override fun toggle() {
        if (player.playbackState == Player.STATE_IDLE && player.mediaItemCount > 0) { player.prepare(); player.play() } else super.toggle()
    }

    private companion object { const val KEEP_EVERY_MS = 10_000L }
}
