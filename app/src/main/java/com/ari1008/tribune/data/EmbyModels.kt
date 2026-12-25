// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNamingStrategy

/** Emby's JSON is PascalCase and mixes text and number ids: lenient reading turns both into text. */
@OptIn(ExperimentalSerializationApi::class)
val EmbyJson = Json {
    ignoreUnknownKeys = true
    isLenient = true
    coerceInputValues = true
    explicitNulls = false
    encodeDefaults = true
    namingStrategy = object : JsonNamingStrategy {
        override fun serialNameForJson(descriptor: SerialDescriptor, elementIndex: Int, serialName: String) =
            serialName.replaceFirstChar(Char::uppercaseChar)
    }
}

/** Emby counts time in ticks of 100 ns. */
const val TICKS_PER_MS = 10_000L

@Serializable data class PublicSystemInfo(
    val id: String? = null, val serverName: String? = null, val version: String? = null, val productName: String? = null,
) { val kind get() = if (productName == "Jellyfin Server") ServerKind.JELLYFIN else ServerKind.EMBY }

/** A code shown here and approved on a device already signed in. Jellyfin only. */
@Serializable data class QuickConnect(val authenticated: Boolean = false, val secret: String? = null, val code: String? = null)
@Serializable data class QuickConnectRequest(val secret: String)
/** Where an intro or the credits are, as Jellyfin tells it. */
@Serializable data class Segments(val items: List<Segment> = emptyList())
@Serializable data class Segment(val type: String? = null, val startTicks: Long = 0, val endTicks: Long = 0)

@Serializable data class AuthRequest(val username: String, val pw: String)
@Serializable data class AuthResult(val accessToken: String? = null, val serverId: String? = null, val user: EmbyUser? = null)
@Serializable data class EmbyUser(val id: String? = null, val name: String? = null, val policy: EmbyPolicy? = null)
@Serializable data class EmbyPolicy(val isAdministrator: Boolean = false, val enableContentDownloading: Boolean = true)
@Serializable data class ConnectExchange(val localUserId: String? = null, val accessToken: String? = null)

@Serializable data class ItemsResult(val items: List<EmbyItem> = emptyList(), val totalRecordCount: Int = 0)

@Serializable data class EmbyItem(
    val id: String,
    val name: String = "",
    val type: String = "",
    val collectionType: String? = null,
    val locationType: String? = null,
    val overview: String? = null,
    val productionYear: Int? = null,
    val premiereDate: String? = null,
    val officialRating: String? = null,
    val communityRating: Double? = null,
    val runTimeTicks: Long? = null,
    val genres: List<String>? = null,
    val people: List<EmbyPerson>? = null,
    val chapters: List<EmbyChapter>? = null,
    val childCount: Int? = null,
    val seriesId: String? = null,
    val seriesName: String? = null,
    val seasonId: String? = null,
    val indexNumber: Int? = null,
    val parentIndexNumber: Int? = null,
    val userData: EmbyUserData? = null,
    val imageTags: Map<String, String>? = null,
    val backdropImageTags: List<String>? = null,
    val parentBackdropItemId: String? = null,
    val parentBackdropImageTags: List<String>? = null,
    val parentLogoItemId: String? = null,
    val parentLogoImageTag: String? = null,
    val seriesPrimaryImageTag: String? = null,
    val mediaSources: List<EmbySource>? = null,
    val providerIds: Map<String, String?>? = null,
    val studios: List<EmbyStudio>? = null,
    val productionLocations: List<String>? = null,
    // Music
    val album: String? = null,
    val albumId: String? = null,
    val albumPrimaryImageTag: String? = null,
    val albumArtist: String? = null,
    val albumArtists: List<EmbyName>? = null,
    val artistItems: List<EmbyName>? = null,
    val normalizationGain: Double? = null,
    // Photos
    val dateCreated: String? = null, val path: String? = null, val width: Int? = null, val height: Int? = null, val recursiveItemCount: Int? = null,
    val primaryImageItemId: String? = null, val primaryImageTag: String? = null, val latitude: Double? = null, val longitude: Double? = null,
    val cameraMake: String? = null, val cameraModel: String? = null, val aperture: Double? = null, val exposureTime: Double? = null, val isoSpeedRating: Int? = null, val focalLength: Double? = null,
)
@Serializable data class EmbyName(val id: String? = null, val name: String? = null)

@Serializable data class EmbyStudio(val name: String? = null)
@Serializable data class EmbyUserData(
    val playbackPositionTicks: Long = 0, val played: Boolean = false, val isFavorite: Boolean = false, val unplayedItemCount: Int? = null,
    val lastPlayedDate: String? = null,
)

@Serializable data class EmbyPerson(
    val id: String? = null, val name: String? = null, val role: String? = null, val type: String? = null, val primaryImageTag: String? = null,
)

/** Only `markerType` says that a chapter is an intro or the credits, never its name. */
@Serializable data class EmbyChapter(val startPositionTicks: Long = 0, val name: String? = null, val markerType: String = "Chapter")

@Serializable data class PlaybackInfo(
    val mediaSources: List<EmbySource> = emptyList(), val playSessionId: String? = null, val errorCode: String? = null,
)

@Serializable data class EmbySource(
    val id: String? = null,
    val itemId: String? = null,
    val name: String? = null,
    val container: String? = null,
    val path: String? = null,
    val size: Long? = null,
    val bitrate: Long? = null,
    val runTimeTicks: Long? = null,
    val supportsDirectPlay: Boolean = false,
    val supportsTranscoding: Boolean = false,
    /** Holds the live token: never log it. */
    val transcodingUrl: String? = null,
    val mediaStreams: List<EmbyStream> = emptyList(),
    val defaultAudioStreamIndex: Int? = null,
    val defaultSubtitleStreamIndex: Int? = null,
)

@Serializable data class EmbyStream(
    val index: Int = -1,
    val type: String = "",
    val codec: String? = null,
    val language: String? = null,
    val title: String? = null,
    val displayTitle: String? = null,
    val isDefault: Boolean = false,
    val isForced: Boolean = false,
    val isExternal: Boolean = false,
    val isTextSubtitleStream: Boolean = false,
    val width: Int? = null,
    val height: Int? = null,
    val channels: Int? = null,
    val realFrameRate: Double? = null,
    val extendedVideoType: String? = null,
    /** Jellyfin's word for the same: SDR, HDR10, HLG, DOVI… */
    val videoRangeType: String? = null,
)

@Serializable data class PlaybackInfoRequest(
    val userId: String,
    val mediaSourceId: String? = null,
    val maxStreamingBitrate: Long = MAX_BITRATE,
    val audioStreamIndex: Int? = null,
    val subtitleStreamIndex: Int? = null,
    val enableDirectPlay: Boolean,
    val enableDirectStream: Boolean = enableDirectPlay,
    val enableTranscoding: Boolean = true,
    val allowVideoStreamCopy: Boolean? = null,
    val deviceProfile: DeviceProfile,
)

/** Above any 4K file: the server never lowers the quality unless it has to convert. */
const val MAX_BITRATE = 400_000_000L

@Serializable data class DeviceProfile(
    val maxStreamingBitrate: Long = MAX_BITRATE,
    val directPlayProfiles: List<DirectPlayProfile>,
    val transcodingProfiles: List<TranscodingProfile>,
    val codecProfiles: List<CodecProfile>,
    val subtitleProfiles: List<SubtitleProfile>,
)
@Serializable data class DirectPlayProfile(val type: String, val container: String, val videoCodec: String, val audioCodec: String)
@Serializable data class TranscodingProfile(
    val container: String = "ts", val type: String = "Video", val videoCodec: String, val audioCodec: String,
    val protocol: String = "hls", val context: String = "Streaming", val maxAudioChannels: String = "6",
    val breakOnNonKeyFrames: Boolean = true,
)
@Serializable data class CodecProfile(val type: String = "Video", val codec: String, val conditions: List<ProfileCondition>)
@Serializable data class ProfileCondition(val condition: String, val property: String, val value: String, val isRequired: Boolean = false)
@Serializable data class SubtitleProfile(val format: String, val method: String)

@Serializable data class PlaybackReport(
    val itemId: String, val mediaSourceId: String?, val playSessionId: String, val positionTicks: Long,
    val isPaused: Boolean, val canSeek: Boolean = true, val playMethod: String,
)
