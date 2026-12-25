// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.alerts.LikedTitle
import com.ari1008.tribune.catalog.CatalogSource
import com.ari1008.tribune.downloads.Conversion
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import okhttp3.Request

/** A server the person signed in to, whatever its make. What plays is told in Emby's words, which Jellyfin shares and Plex is put into. */
interface MediaServer : TitleSource, CatalogSource {
    val account: Account
    val downloads: ServerDownloads
    val music: MusicSource
    val photos: PhotoSource
    fun changed()

    /** The servers behind it: itself alone, unless it stands for several. */
    override val parts: List<MediaServer> get() = listOf(this)
    /** The server that has a title, a library, a song or a photo. */
    fun of(id: String): MediaServer = this
    /** What to call one of [parts]. */
    fun label(of: MediaServer): String = of.account.serverName
    /** The servers that did not answer last time, when others did. */
    val silent: StateFlow<List<String>> get() = NONE_SILENT
    /** The same title on the other servers. */
    suspend fun copies(title: Title): List<TitleCopy> = emptyList()

    suspend fun home(): Home
    /** The collections the server keeps, such as a saga. */
    suspend fun sagas(): List<Title>
    suspend fun saga(id: String): List<Title>
    /** The favourite films and series other catalogs also know. */
    suspend fun liked(): List<LikedTitle>

    suspend fun skips(id: String): List<SkipRange>
    suspend fun playback(id: String, ask: (userId: String) -> PlaybackInfoRequest): PlaybackInfo
    fun fileUrl(titleId: String, source: EmbySource, session: String?): String
    fun subtitleUrl(titleId: String, source: EmbySource, index: Int): String
    /** What the file at [subtitleUrl] is written in. */
    fun subtitleType(stream: EmbyStream): String = "application/x-subrip"
    /** Its addresses mean something to this app alone: a TV has to be handed the film by this device. */
    val isReachedByAppOnly: Boolean get() = false
    /** An address the server gave without its host. */
    fun resolve(serverRelative: String): String
    /** The original file, to read a part of. */
    fun file(titleId: String, version: String?): Request.Builder

    /** The server writes the resume point and the watched mark from these alone. */
    suspend fun report(event: PlaybackEvent, report: PlaybackReport)
    /** Frees the server at once instead of after some minutes. */
    suspend fun stopConversion(session: String)
    suspend fun signOut()
}

private val NONE_SILENT = MutableStateFlow(emptyList<String>())

enum class PlaybackEvent { STARTED, PROGRESS, STOPPED }

/** Everything a title needs to be kept on the device. */
class DownloadPlan(val title: Title, val sources: List<EmbySource>, val skips: List<SkipRange>)

/** What a server is asked for a download. */
/** A smaller copy sent as it is made. Put end to end, the pieces are the film. Their addresses hold the token: never kept. */
class FilePieces(val all: List<Request.Builder>, val close: suspend () -> Unit)

interface ServerDownloads {
    suspend fun isAllowed(): Boolean
    suspend fun plan(id: String): DownloadPlan
    /** Called before the others for a title that was planned long ago. */
    suspend fun ready(titleId: String, sourceId: String?) = Unit
    /** The file as it is, in as many pieces as needed. */
    fun original(titleId: String, sourceId: String?): Request.Builder
    fun subtitle(titleId: String, source: EmbySource, index: Int): Request.Builder

    /** The subtitles worth saving beside the file, when it is the original or when the server made it smaller. */
    fun besides(source: EmbySource, isSmaller: Boolean): List<EmbyStream> = source.mediaStreams.filter { it.type == "Subtitle" && it.isExternal && it.isTextSubtitleStream }

    // A smaller copy made by the server: whole before it is sent (Emby, Plex), or piece after piece (Jellyfin).

    val convertsInPieces: Boolean get() = false
    /** Null when the server converts nothing for this account. */
    suspend fun pieces(titleId: String, sourceId: String?, kbps: Int): FilePieces? = null
    /** Null when the server converts nothing for this account. */
    suspend fun convert(titleId: String, sourceId: String?, kbps: Int): Conversion? = null
    /** From 0 to 100, or null once the file is ready. */
    suspend fun progress(conversion: Conversion): Int? = throw ServerError.NotFound()
    suspend fun sideFiles(conversion: Conversion): List<Pair<EmbyStream, Request.Builder>> = emptyList()
    fun converted(conversion: Conversion): Request.Builder = throw ServerError.NotFound()
    suspend fun forget(conversion: Conversion) = Unit

    suspend fun lastSeen(id: String): Long
    suspend fun tell(id: String, positionMs: Long, isPlayed: Boolean)
}
