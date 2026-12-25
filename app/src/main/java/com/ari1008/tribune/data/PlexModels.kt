// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.jsonPrimitive

/** Plex mixes text and numbers from one version to the next: lenient reading turns both into what is asked for. */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
val PlexJson = Json { ignoreUnknownKeys = true; isLenient = true; coerceInputValues = true; explicitNulls = false }

/** Plex writes a yes as `true`, `1` or `"1"`. */
object PlexYes : KSerializer<Boolean> {
    override val descriptor = PrimitiveSerialDescriptor("PlexYes", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Boolean) = encoder.encodeBoolean(value)
    override fun deserialize(decoder: Decoder) = ((decoder as? JsonDecoder)?.decodeJsonElement()?.jsonPrimitive?.content ?: decoder.decodeString()).let { it == "true" || it == "1" }
}

@Serializable data class PlexAnswer(@SerialName("MediaContainer") val box: PlexBox = PlexBox())
@Serializable data class PlexBox(
    val totalSize: Int? = null, val size: Int? = null, val machineIdentifier: String? = null, val friendlyName: String? = null,
    val generalDecisionCode: Int? = null, val transcodeDecisionCode: Int? = null,
    @SerialName("Metadata") val items: List<PlexItem> = emptyList(),
    @SerialName("DownloadQueue") val queues: List<PlexQueue> = emptyList(),
    @SerialName("AddedQueueItems") val added: List<PlexQueue> = emptyList(),
    @SerialName("DownloadQueueItem") val queued: List<PlexQueued> = emptyList(),
    @SerialName("Hub") val hubs: List<PlexHub> = emptyList(),
    @SerialName("Directory") val folders: List<PlexFolder> = emptyList(),
)
@Serializable data class PlexQueue(val id: Long)
/** A title the server makes smaller for a download. */
@Serializable data class PlexQueued(val id: Long, val key: String? = null, val status: String = "", @SerialName("TranscodeSession") val work: PlexWork? = null)
@Serializable data class PlexWork(val progress: Double = 0.0)
/** A library, or a person a search found. */
@Serializable data class PlexFolder(val key: String? = null, val type: String? = null, val title: String? = null, val agent: String? = null, val id: String? = null, val tag: String? = null)
@Serializable data class PlexHub(
    val type: String? = null, val title: String? = null,
    @SerialName("Metadata") val items: List<PlexItem> = emptyList(), @SerialName("Directory") val folders: List<PlexFolder> = emptyList(),
)

@Serializable data class PlexTag(
    val id: String? = null, val tag: String? = null, val role: String? = null, val thumb: String? = null,
    /** How the titles of this person are asked for, such as "actor=49". */
    val filter: String? = null,
)
@Serializable data class PlexGuid(val id: String? = null)
@Serializable data class PlexImage(val type: String? = null, val url: String? = null)
@Serializable data class PlexMarker(val type: String? = null, val startTimeOffset: Long = 0, val endTimeOffset: Long = 0)
@Serializable data class PlexNext(@SerialName("Metadata") val items: List<PlexItem> = emptyList())

@Serializable data class PlexItem(
    val ratingKey: String? = null, val type: String? = null, val title: String = "", val summary: String? = null, val year: Int? = null,
    val contentRating: String? = null, val rating: Double? = null, val audienceRating: Double? = null, val userRating: Double? = null,
    val duration: Long? = null, val viewOffset: Long? = null, val viewCount: Int? = null, val lastViewedAt: Long? = null, val originallyAvailableAt: String? = null,
    val index: Int? = null, val parentIndex: Int? = null, val childCount: Int? = null, val leafCount: Int? = null, val viewedLeafCount: Int? = null,
    val parentRatingKey: String? = null, val parentTitle: String? = null, val parentThumb: String? = null, val parentYear: Int? = null,
    val grandparentRatingKey: String? = null, val grandparentTitle: String? = null, val grandparentThumb: String? = null, val grandparentArt: String? = null,
    val thumb: String? = null, val art: String? = null, val studio: String? = null, val originalTitle: String? = null,
    @SerialName("Genre") val genres: List<PlexTag> = emptyList(), @SerialName("Country") val countries: List<PlexTag> = emptyList(),
    @SerialName("Role") val roles: List<PlexTag> = emptyList(), @SerialName("Director") val directors: List<PlexTag> = emptyList(),
    @SerialName("Writer") val writers: List<PlexTag> = emptyList(),
    @SerialName("Guid") val guids: List<PlexGuid> = emptyList(), @SerialName("Image") val images: List<PlexImage> = emptyList(),
    @SerialName("Marker") val markers: List<PlexMarker> = emptyList(), @SerialName("Media") val media: List<PlexMedia> = emptyList(),
    @SerialName("OnDeck") val onDeck: PlexNext? = null,
    val librarySectionID: String? = null, val composite: String? = null, @Serializable(PlexYes::class) @SerialName("smart") val isSmart: Boolean = false,
    val key: String? = null, val addedAt: Long? = null, @SerialName("Geolocation") val geolocation: PlexPlace? = null,
)
@Serializable data class PlexPlace(@SerialName("Coordinates") val point: PlexPoint? = null)
@Serializable data class PlexPoint(val latitude: Double, val longitude: Double)

@Serializable data class PlexMedia(
    val id: String? = null, val duration: Long? = null, val bitrate: Long? = null, val width: Int? = null, val height: Int? = null, val container: String? = null,
    val title: String? = null, val videoFrameRate: String? = null,
    val make: String? = null, val model: String? = null, val lens: String? = null, val aperture: String? = null, val exposure: String? = null, val iso: String? = null, @SerialName("Part") val parts: List<PlexPart> = emptyList(),
)
@Serializable data class PlexPart(
    val id: String? = null, val key: String? = null, val file: String? = null, val size: Long? = null, val container: String? = null, val duration: Long? = null,
    @SerialName("Stream") val streams: List<PlexStream> = emptyList(),
)
@Serializable data class PlexStream(
    val id: Int = -1, val streamType: Int = 0, val codec: String? = null, val key: String? = null, val languageCode: String? = null, val languageTag: String? = null,
    val language: String? = null, val title: String? = null, val displayTitle: String? = null, val extendedDisplayTitle: String? = null,
    val width: Int? = null, val height: Int? = null, val channels: Int? = null, val frameRate: Double? = null, val colorTrc: String? = null, val gain: Double? = null,
    @Serializable(PlexYes::class) @SerialName("DOVIPresent") val isDolbyVision: Boolean = false,
    @Serializable(PlexYes::class) @SerialName("default") val isDefault: Boolean = false,
    @Serializable(PlexYes::class) @SerialName("forced") val isForced: Boolean = false,
    @Serializable(PlexYes::class) @SerialName("selected") val isSelected: Boolean = false,
)

// plex.tv

@Serializable data class PlexPin(val id: Long, val code: String, val authToken: String? = null)
@Serializable data class PlexMe(val uuid: String? = null, val title: String? = null, val username: String? = null, val friendlyName: String? = null, val authToken: String? = null)
/** Someone of a Plex Home. */
@Serializable data class PlexMember(
    val uuid: String, val title: String = "",
    /** Asks for its four digits. */
    @Serializable(PlexYes::class) @SerialName("protected") val hasPin: Boolean = false,
)
@Serializable data class PlexMembers(val users: List<PlexMember> = emptyList())
@Serializable data class PlexDevice(
    val name: String = "", val clientIdentifier: String = "", val provides: String = "", val accessToken: String? = null, val connections: List<PlexConnection> = emptyList(),
) { val isServer get() = provides.split(',').any { it.trim() == "server" } }
@Serializable data class PlexConnection(
    val uri: String = "", val address: String = "", val port: Int = 32400,
    @Serializable(PlexYes::class) val local: Boolean = false, @Serializable(PlexYes::class) val relay: Boolean = false,
)
