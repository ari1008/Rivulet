// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.downloads.Conversion
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import okhttp3.Request

/** What an Emby server is asked for a download. */
class EmbyDownloads(private val server: EmbyServer) {
    private val client get() = server.client
    private val user get() = server.account.userId

    suspend fun isAllowed(): Boolean {
        val policy = client.get<EmbyUser>("Users/$user").policy ?: return true
        return policy.isAdministrator || policy.enableContentDownloading
    }

    suspend fun item(id: String): EmbyItem = client.get("Users/$user/Items/$id")

    /** The file as it is, in as many pieces as needed. */
    fun original(titleId: String, sourceId: String?): Request.Builder =
        client.request("Items/$titleId/Download", listOfNotNull(sourceId?.let { "MediaSourceId" to it }))

    /** Always as SRT, which the server makes from any text subtitle. */
    fun subtitle(titleId: String, source: EmbySource, index: Int): Request.Builder =
        client.request("Videos/${source.itemId ?: titleId}/${source.id}/Subtitles/$index/0/Stream.srt")

    // A smaller copy, made by the server's own conversion jobs. It needs Emby Premiere: without it a job is refused, or stays queued.

    /** Takes over the job already asked for. Null when the server converts nothing for this account. */
    suspend fun convert(titleId: String, kbps: Int): Conversion? {
        client.send("POST", "Sessions/Capabilities/Full", body = EmbyJson.encodeToString(DownloadDevice()))
        jobs().firstOrNull { it.itemId == titleId && it.status in OPEN }?.conversion?.let { return it }
        val options: SyncOptions = client.get("Sync/Options", "UserId" to user, "ItemIds" to titleId, "TargetId" to server.deviceId)
        val converting = options.qualityOptions.filter { !it.isOriginalQuality && it.id != null && it.id != "original" }
        val quality = (converting.firstOrNull { it.id == "custom" } ?: converting.firstOrNull { it.isDefault } ?: converting.firstOrNull())?.id ?: return null
        val made: SyncCreation = client.post("Sync/Jobs", EmbyJson.encodeToString(SyncRequest(user, server.deviceId, listOf(titleId), quality, kbps * 1000)))
        // Some servers fill the job in after they answer.
        val item = made.jobItems.firstOrNull() ?: made.job?.id?.let { job -> jobs().firstOrNull { it.jobId == job } }
        return item?.conversion ?: throw ServerError.NotFound()
    }

    /** From 0 to 100, or null once the file is ready. */
    suspend fun progress(conversion: Conversion): Int? {
        val item = jobs().firstOrNull { it.id == conversion.item } ?: throw ServerError.NotFound()
        return when (item.status) {
            "Failed", "Cancelled" -> throw ServerError.NotPlayable()
            // A transfer cut short leaves it "Transferring", and the file is still there.
            "ReadyToTransfer", "Transferring", "Synced" -> null
            else -> item.progress.toInt().coerceIn(0, 100)
        }
    }

    /** The subtitles the conversion left beside its file. */
    suspend fun sideFiles(conversion: Conversion): List<Pair<EmbyStream, Request.Builder>> {
        val item = jobs().firstOrNull { it.id == conversion.item } ?: return emptyList()
        return item.mediaSource?.mediaStreams.orEmpty().filter { it.type == "Subtitle" && it.isExternal }.mapNotNull { stream ->
            val name = item.additionalFiles.firstOrNull { it.type == "Subtitles" && it.index == stream.index }?.name ?: return@mapNotNull null
            stream to client.request("Sync/JobItems/${conversion.item}/AdditionalFiles", listOf("Name" to name))
        }
    }

    fun converted(conversion: Conversion): Request.Builder = client.request("Sync/JobItems/${conversion.item}/File")

    /** Removes the job and its copy, never the library's file. */
    suspend fun forget(conversion: Conversion) { client.send("DELETE", "Sync/Jobs/${conversion.job}") }

    private suspend fun jobs(): List<SyncItem> = client.get<SyncItems>("Sync/JobItems", "TargetId" to server.deviceId).items

    // Where a downloaded title was left

    suspend fun lastSeen(id: String): Long = item(id).userData?.lastPlayedDate?.let { runCatching { java.time.Instant.parse(it).toEpochMilli() }.getOrNull() } ?: 0

    /** Emby wants both together, or it changes the one that is missing. */
    suspend fun tell(id: String, positionMs: Long, isPlayed: Boolean) {
        client.send("POST", "Users/$user/Items/$id/UserData", body = EmbyJson.encodeToString(SeenUpdate(positionMs * TICKS_PER_MS, isPlayed)))
    }

    private companion object { val OPEN = setOf("Queued", "Converting", "ReadyToTransfer", "Transferring") }
}

@Serializable private data class SeenUpdate(val playbackPositionTicks: Long, val played: Boolean)
@Serializable private data class SyncOptions(val qualityOptions: List<SyncQuality> = emptyList())
@Serializable private data class SyncQuality(val id: String? = null, val isOriginalQuality: Boolean = false, val isDefault: Boolean = false)
@Serializable private data class SyncRequest(val userId: String, val targetId: String, val itemIds: List<String>, val quality: String, val bitrate: Int)
@Serializable private data class SyncCreation(val job: SyncJob? = null, val jobItems: List<SyncItem> = emptyList())
@Serializable private data class SyncJob(val id: String? = null)
@Serializable private data class SyncItems(val items: List<SyncItem> = emptyList())
@Serializable private data class SyncFile(val type: String? = null, val name: String? = null, val index: Int? = null)
@Serializable private data class SyncItem(
    val id: String? = null, val jobId: String? = null, val itemId: String? = null, val status: String? = null,
    val progress: Double = 0.0, val mediaSource: EmbySource? = null, val additionalFiles: List<SyncFile> = emptyList(),
) {
    val conversion: Conversion? get() = Conversion(jobId ?: return null, id ?: return null)
}

/** This device takes downloads: any file as it is, and H.264 with AAC when the server has to make a smaller one. */
@Serializable private data class DownloadDevice(
    val supportsSync: Boolean = true, val playableMediaTypes: List<String> = listOf("Video", "Audio"), val deviceProfile: DownloadProfile = DownloadProfile(),
)
@Serializable private data class DownloadProfile(
    val maxStreamingBitrate: Long = MAX_BITRATE,
    val directPlayProfiles: List<MediaType> = listOf(MediaType("Video"), MediaType("Audio")),
    val transcodingProfiles: List<TranscodingProfile> = listOf(
        TranscodingProfile(container = "mp4", videoCodec = "h264", audioCodec = "aac", protocol = "http", context = "Static", breakOnNonKeyFrames = false),
    ),
    val subtitleProfiles: List<SubtitleProfile> = listOf(SubtitleProfile("srt", "External")),
)
@Serializable private data class MediaType(val type: String)
