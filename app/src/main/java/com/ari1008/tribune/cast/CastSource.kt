// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.CodecProfile
import com.ari1008.tribune.data.DeviceProfile
import com.ari1008.tribune.data.EmbyReports
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.EmbySource
import com.ari1008.tribune.data.EmbyStream
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.PlaybackInfoRequest
import com.ari1008.tribune.data.PlaybackReport
import com.ari1008.tribune.data.ProfileCondition
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.TICKS_PER_MS
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TranscodingProfile
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.LiveTv
import com.ari1008.tribune.live.Programme
import com.ari1008.tribune.player.Track

/** What the TV, the notification and the remote control say is playing. */
data class CastItem(val title: String, val subtitle: String?, val artwork: String?, val isLive: Boolean)

/** An address may hold a login or a token: never log it. */
class CastStream(val address: String, val startMs: Long = 0, val headers: Map<String, String> = emptyMap(), val needsRelay: Boolean = false)

/** Something the app can hand to a Chromecast: a title of the server or a channel. */
interface CastSource {
    val item: CastItem
    /** The server's length, for a TV that does not say. */
    val durationMs: Long
    val audioTracks: List<Track> get() = emptyList()
    val subtitles: List<Track> get() = emptyList()
    val audioIndex: Int? get() = null
    val subtitleIndex: Int? get() = null
    fun chooseAudio(index: Int) = Unit
    fun chooseSubtitle(index: Int?) = Unit

    /** The stream to play from [atMs], or from where the source starts. Called again after a change of track. */
    suspend fun open(atMs: Long?): CastStream
    /** The TV has taken the stream, so what [open] left behind can go. */
    fun loaded() = Unit
    fun moved(isPaused: Boolean, positionMs: Long) = Unit
    fun tick(positionMs: Long) = Unit
    /** The last word on what is leaving the TV. */
    fun finish(positionMs: Long)
    /** What follows by itself, if anything. */
    suspend fun next(): CastSource? = null
}

/** What every Chromecast reads: H.264 up to 1080p with stereo AAC. Subtitles are drawn in by the server. */
internal val castProfile = DeviceProfile(
    maxStreamingBitrate = CAST_BITRATE,
    directPlayProfiles = emptyList(),
    transcodingProfiles = listOf(TranscodingProfile(videoCodec = "h264", audioCodec = "aac", maxAudioChannels = "2")),
    codecProfiles = listOf(CodecProfile(codec = "h264", conditions = listOf(
        ProfileCondition("LessThanEqual", "Width", "1920"), ProfileCondition("LessThanEqual", "Height", "1080"),
        ProfileCondition("LessThanEqual", "VideoBitDepth", "8"), ProfileCondition("LessThanEqual", "VideoLevel", "42"),
    ))),
    subtitleProfiles = emptyList(),
)
/** What Wi-Fi carries to an older Chromecast. */
private const val CAST_BITRATE = 8_000_000L

/** A film or an episode: its server converts it when the TV could not read it, and hears where it is. */
class EmbyCastSource(
    private val app: TribuneApp, private val server: MediaServer, val title: Title, val versionId: String?,
    private val startMs: Long, override var audioIndex: Int? = null, override var subtitleIndex: Int? = null,
    /** Without a choice made here, the server's own stands. */
    private var hasChosen: Boolean = false,
) : CastSource {
    private class Opening(val source: EmbySource, val session: String)

    private var opening: Opening? = null
    private var left: Opening? = null
    private var positionMs = startMs
    private var isPaused = false
    private var isOver = false
    private val reports = EmbyReports(app.background, server)
    private val scrobbler = app.scrobbler()

    override val item = CastItem(
        title.headline, if (title.kind == Kind.EPISODE) listOfNotNull(title.seasonNumber?.let { s -> title.number?.let { "S$s E$it" } }, title.name.ifEmpty { null }).joinToString(" · ") else title.year?.toString(),
        (title.poster ?: title.still)?.sized(600)?.takeIf { !server.isReachedByAppOnly }, isLive = false,
    )
    /** Known still once it has ended. */
    override var durationMs = title.runtimeMs; private set
    override var audioTracks = emptyList<Track>(); private set
    override var subtitles = emptyList<Track>(); private set
    override fun chooseAudio(index: Int) { audioIndex = index; hasChosen = true }
    override fun chooseSubtitle(index: Int?) { subtitleIndex = index; hasChosen = true }

    override suspend fun open(atMs: Long?): CastStream {
        val from = atMs ?: startMs
        val info = server.playback(title.id) { user ->
            PlaybackInfoRequest(
                user, versionId, audioStreamIndex = audioIndex, subtitleStreamIndex = if (hasChosen) subtitleIndex ?: -1 else null,
                maxStreamingBitrate = CAST_BITRATE, enableDirectPlay = false, deviceProfile = castProfile,
            )
        }
        val source = info.mediaSources.firstOrNull { it.id == versionId } ?: info.mediaSources.first()
        val address = source.transcodingUrl ?: throw ServerError.NotPlayable()
        // Two conversions share nothing: the one before goes once the TV has let it go.
        left = opening ?: left
        opening = Opening(source, info.playSessionId ?: throw ServerError.NotPlayable())
        source.runTimeTicks?.div(TICKS_PER_MS)?.takeIf { it > 0 }?.let { durationMs = it }
        positionMs = from; isOver = false
        audioTracks = source.mediaStreams.filter { it.type == "Audio" && !it.isExternal }.map { it.track() }
        subtitles = source.mediaStreams.filter { it.type == "Subtitle" }.map { it.track() }
        if (!hasChosen) {
            audioIndex = source.defaultAudioStreamIndex ?: audioTracks.firstOrNull()?.index
            subtitleIndex = source.defaultSubtitleStreamIndex?.takeIf { it >= 0 }
        }
        return CastStream(server.resolve(address), from, needsRelay = server.isReachedByAppOnly)
    }

    private fun EmbyStream.track() = Track(index, displayTitle ?: title ?: language)

    override fun loaded() { left?.let { reports.stop(report(it), it.session) }; left = null; opening?.let { reports.start(report(it)); scrobbler.report(title, true, positionMs, durationMs) } }

    override fun moved(isPaused: Boolean, positionMs: Long) {
        this.isPaused = isPaused; this.positionMs = positionMs
        opening?.let { reports.now(report(it)); scrobbler.report(title, !isPaused, positionMs, durationMs) }
    }

    override fun tick(positionMs: Long) { this.positionMs = positionMs; opening?.let { reports.tick(report(it)) } }

    override fun finish(positionMs: Long) {
        if (isOver) return
        isOver = true
        if (positionMs > 0) this.positionMs = positionMs
        scrobbler.stop(this.positionMs, durationMs)
        // A change of track that was not over: the server still knows the one before.
        val known = left ?: opening
        if (left != null) opening?.let { reports.stop(null, it.session) }
        known?.let { reports.stop(report(it), it.session) }
        left = null; opening = null
    }

    override suspend fun next(): CastSource? =
        server.after(title)?.let { EmbyCastSource(app, server, it, null, 0) }

    private fun report(of: Opening) = PlaybackReport(title.id, of.source.id, of.session, positionMs * TICKS_PER_MS, isPaused, playMethod = "Transcode")
}

/** A channel, always passed on by this device: a provider's stream is seldom in a form the TV opens by itself. */
class LiveCastSource(private val app: TribuneApp, val channel: Channel, val group: String) : CastSource {
    private var programmes = emptyList<Programme>()
    private val isHidden get() = app.adults.shield.value.hides(listOfNotNull(channel.group), channel.isAdult)

    /** The name of a hidden channel must not show on the lock screen, nor to whoever opens the app next. */
    override val item: CastItem get() {
        if (isHidden) return CastItem(app.getString(com.ari1008.tribune.R.string.app_name), null, null, true)
        val now = System.currentTimeMillis()
        val on = programmes.firstOrNull { it.isOn(now) }
        return CastItem(on?.title ?: channel.name, channel.name.takeIf { on != null }, channel.logo, true)
    }
    override val durationMs = 0L

    override suspend fun open(atMs: Long?): CastStream {
        val source = app.live.state.value.source
        val address = channel.url ?: source?.stream(channel.id.removePrefix("xc")) ?: throw CastError.CannotPlay()
        app.line.take(this)
        programmes = runCatching { app.live.programmes(channel) }.getOrDefault(emptyList())
        return CastStream(address, headers = mapOf("User-Agent" to LiveTv.USER_AGENT) + channel.headers, needsRelay = true)
    }

    override fun finish(positionMs: Long) = app.line.release(this)
}
