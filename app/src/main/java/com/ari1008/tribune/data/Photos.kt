// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.MonthDay
import java.time.OffsetDateTime
import java.time.ZoneId
import java.util.Locale
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlinx.serialization.Serializable

enum class PhotoKind { FOLDER, PHOTO, CLIP }

/** A photo, a clip among them, or a folder of both. */
data class Photo(
    val id: String, val name: String, val kind: PhotoKind, val day: LocalDate? = null, val count: Int? = null,
    val thumb: Picture? = null, val full: Picture? = null, val favorite: Boolean = false, val details: PhotoDetails = PhotoDetails(),
)

/** What the camera wrote. Each server tells its part of it. */
data class PhotoDetails(
    /** By the clock of the place it was taken in, when [hasTime]. */
    val takenAt: LocalDateTime? = null, val hasTime: Boolean = false, val make: String? = null, val model: String? = null, val lens: String? = null,
    val fNumber: Double? = null, val exposure: Double? = null, val iso: Int? = null, val focal: Double? = null,
    val width: Int? = null, val height: Int? = null, val file: String? = null, val latitude: Double? = null, val longitude: Double? = null,
) {
    /** Some makes repeat their name in their models. */
    val camera: String? get() = when { make == null || model?.startsWith(make, ignoreCase = true) == true -> model; model == null -> make; else -> "$make $model" }
    val settings: String? get() = listOfNotNull(
        fNumber?.let { "f/${short(it)}" }, exposure?.let { if (it < 1 && it > 0) "1/${(1 / it).roundToInt()} s" else "${short(it)} s" }, iso?.let { "ISO $it" }, focal?.let { "${it.roundToInt()} mm" },
    ).joinToString(" · ").ifEmpty { null }
    val size: String? get() = if (width != null && height != null) "$width × $height" else null

    private fun short(value: Double) = if (value % 1 == 0.0) "${value.toLong()}" else String.format(Locale.ROOT, "%.1f", value)
}

enum class PhotoSort { TAKEN, ADDED, NAME }
enum class PhotoShow { ALL, PHOTOS, CLIPS }

/** Which photos, and in what order. Days are written as 2024-07-14. */
@Serializable data class PhotoQuery(
    val sort: PhotoSort = PhotoSort.TAKEN, val ascending: Boolean = false, val show: PhotoShow = PhotoShow.ALL,
    val favorites: Boolean = false, val shuffled: Boolean = false, val from: String? = null, val to: String? = null,
) {
    /** Folders are the way through a library, not an answer to a question about its photos. */
    val hasFolders get() = !favorites && !shuffled && from == null
}

/** What a server is asked about photos. */
interface PhotoSource {
    val sorts: List<PhotoSort>
    /** Whether a list of photos says where each was taken. Emby only knows it of one photo at a time, if at all. */
    val hasPlaces: Boolean get() = false
    suspend fun libraries(): List<Library>
    suspend fun folders(library: String, folder: String?): List<Photo>
    suspend fun photos(library: String, folder: String?, query: PhotoQuery, start: Int, limit: Int = 120): Slice<Photo>
    suspend fun years(library: String): List<Int>
    /** All there is to say about one of them. */
    suspend fun details(photo: Photo): PhotoDetails = photo.details
}

object PhotoDays {
    /** Today in the years past, the latest first. The 29th of February only comes back every four years. */
    fun onThisDay(today: LocalDate, years: List<Int>, most: Int = 10): List<LocalDate> =
        years.distinct().filter { it < today.year }.sortedDescending().mapNotNull { year -> MonthDay.from(today).takeIf { it.isValidYear(year) }?.atYear(year) }.take(most)
    /** Another year each day, the same one all day long. */
    fun year(today: LocalDate, years: List<Int>): Int? = years.distinct().filter { it < today.year }.sorted().let { if (it.isEmpty()) null else it[(today.toEpochDay() % it.size).toInt()] }

    /** The server writes the camera's own time as if it were universal: turned to this device's, it could fall on another day. */
    fun written(text: String?): LocalDateTime? = text?.takeIf { !it.startsWith("0001") }?.let { runCatching { LocalDateTime.parse(it.take(19)) }.getOrNull() }
    fun moment(text: String?, zone: ZoneId = ZoneId.systemDefault()): LocalDateTime? = text?.takeIf { !it.startsWith("0001") }?.let { runCatching { OffsetDateTime.parse(it).atZoneSameInstant(zone).toLocalDateTime() }.getOrNull() }
    fun moment(seconds: Long, zone: ZoneId = ZoneId.systemDefault()): LocalDateTime = Instant.ofEpochSecond(seconds).atZone(zone).toLocalDateTime()
    fun fNumber(apex: Double) = (2.0.pow(apex / 2) * 10).roundToInt() / 10.0
}

/** The photos of an Emby or Jellyfin server. */
class EmbyPhotos(private val server: EmbyServer) : PhotoSource {
    private val isJellyfin = server.account.kind == ServerKind.JELLYFIN
    private val client get() = server.client
    override val sorts = listOf(PhotoSort.TAKEN, PhotoSort.NAME)
    override val hasPlaces = isJellyfin

    private suspend fun items(vararg query: Pair<String, String?>): ItemsResult = client.get(server.userItems, *query)

    /** A library of home videos holds both. One without a photo stays with the films. */
    override suspend fun libraries(): List<Library> = server.views().filter { it.collectionType == "homevideos" || it.collectionType == "photos" }.filter {
        items("ParentId" to it.id, "Recursive" to "true", "IncludeItemTypes" to "Photo", "Limit" to "0", "EnableTotalRecordCount" to "true").totalRecordCount > 0
    }.map { Library(it.id, it.name, Kind.PHOTOS) }

    private fun picture(id: String?, tag: String?): Picture? = if (id == null || tag == null) null else Picture(client.url("Items/$id/Images/Primary", listOf("Tag" to tag)).toString(), isSized = true)

    private fun photo(item: EmbyItem): Photo? {
        val kind = when (item.type) { "PhotoAlbum", "Folder" -> PhotoKind.FOLDER; "Photo" -> PhotoKind.PHOTO; "Video" -> PhotoKind.CLIP; else -> return null }
        val picture = when {
            kind == PhotoKind.FOLDER && !isJellyfin -> picture(item.primaryImageItemId, item.primaryImageTag)
            // Emby fails to draw one.
            kind == PhotoKind.CLIP && !isJellyfin -> null
            else -> picture(item.id, item.imageTags?.get("Primary"))
        }
        val taken = PhotoDays.written(item.premiereDate).takeIf { kind == PhotoKind.PHOTO }
        val at = if (taken != null) PhotoDays.written(item.dateCreated) ?: taken else PhotoDays.moment(item.dateCreated)
        return Photo(
            item.id, item.name, kind, taken?.toLocalDate() ?: PhotoDays.moment(item.premiereDate ?: item.dateCreated)?.toLocalDate(), item.recursiveItemCount, picture, picture, item.userData?.isFavorite ?: false,
            PhotoDetails(
                at, at != null, item.cameraMake?.trim()?.ifEmpty { null }, item.cameraModel?.trim()?.ifEmpty { null }, null, item.aperture?.let(PhotoDays::fNumber), item.exposureTime, item.isoSpeedRating, item.focalLength,
                item.width, item.height, item.path?.split('/', '\\')?.last(), item.latitude, item.longitude,
            ),
        )
    }

    override suspend fun folders(library: String, folder: String?) = items(
        "ParentId" to (folder ?: library), "IncludeItemTypes" to "PhotoAlbum,Folder", "Recursive" to "false", "SortBy" to "SortName", "Fields" to "RecursiveItemCount,ChildCount,DateCreated,PrimaryImageAspectRatio",
    ).items.mapNotNull(::photo).filter { it.kind == PhotoKind.FOLDER }

    override suspend fun photos(library: String, folder: String?, query: PhotoQuery, start: Int, limit: Int): Slice<Photo> {
        val way = if (query.ascending) "Ascending" else "Descending"
        val found = items(
            "ParentId" to (folder ?: library), "IncludeItemTypes" to when (query.show) { PhotoShow.ALL -> "Photo,Video"; PhotoShow.PHOTOS -> "Photo"; PhotoShow.CLIPS -> "Video" },
            "Recursive" to "${folder == null || !query.hasFolders}", "SortBy" to if (query.sort == PhotoSort.NAME) "SortName" else "DateCreated,SortName", "SortOrder" to if (query.sort == PhotoSort.NAME) way else "$way,Ascending",
            "StartIndex" to "$start", "Limit" to "$limit", "EnableTotalRecordCount" to "true", "Fields" to "DateCreated,PremiereDate,PrimaryImageAspectRatio,Path,Width,Height",
            "Filters" to "IsFavorite".takeIf { query.favorites }, "MinPremiereDate" to query.from?.let { "${it}T00:00:00Z" }, "MaxPremiereDate" to query.to?.let { "${it}T23:59:59Z" },
        )
        val photos = found.items.mapNotNull(::photo)
        // The server draws a new order for each page, and the same photo would come twice.
        return Slice(if (query.shuffled) photos.shuffled() else photos, found.totalRecordCount)
    }

    override suspend fun years(library: String) = client.get<ItemsResult>("Years", "ParentId" to library, "Recursive" to "true", "IncludeItemTypes" to "Photo", "UserId" to server.account.userId).items.mapNotNull { it.name.toIntOrNull() }
}

/** The photos of a Plex server. */
class PlexPhotos(private val server: PlexServer) : PhotoSource {
    override val sorts = PhotoSort.entries.toList()
    override val hasPlaces = true
    override suspend fun libraries() = server.get("library/sections").folders.filter { it.type == "photo" }.map { Library(it.key.orEmpty(), it.title.orEmpty(), Kind.PHOTOS) }

    private fun photo(item: PlexItem): Photo? {
        val kind = when { item.key?.endsWith("/children") == true -> PhotoKind.FOLDER; item.type == "clip" -> PhotoKind.CLIP; item.type == "photo" -> PhotoKind.PHOTO; else -> return null }
        val day = item.originallyAvailableAt?.let { runCatching { LocalDate.parse(it.take(10)) }.getOrNull() }
        return Photo(
            item.ratingKey ?: return null, item.title, kind, day ?: item.addedAt?.let { PhotoDays.moment(it).toLocalDate() }, null, PlexMapper.picture(item.thumb),
            PlexMapper.picture(item.media.firstOrNull()?.parts?.firstOrNull()?.key.takeIf { kind == PhotoKind.PHOTO } ?: item.thumb), (item.userRating ?: 0.0) > PlexMapper.LIKED, details(item, day),
        )
    }
    private fun details(item: PlexItem, day: LocalDate?): PhotoDetails {
        val media = item.media.firstOrNull()
        val place = item.geolocation?.point
        return PhotoDetails(
            day?.atStartOfDay(), false, media?.make?.trim()?.ifEmpty { null }, media?.model?.trim()?.ifEmpty { null }, media?.lens?.trim()?.ifEmpty { null }, media?.aperture?.removePrefix("f/")?.toDoubleOrNull(),
            media?.exposure?.split('/')?.map { it.toDoubleOrNull() ?: 0.0 }?.let { if (it.size == 2 && it[1] > 0) it[0] / it[1] else it[0].takeIf { s -> s > 0 } }, media?.iso?.toIntOrNull(), null,
            media?.width, media?.height, media?.parts?.firstOrNull()?.file?.split('/', '\\')?.last(), place?.latitude, place?.longitude,
        )
    }

    override suspend fun folders(library: String, folder: String?) =
        server.get("library/sections/$library/all", "type" to "14", "sort" to "titleSort", "parent" to folder, "X-Plex-Container-Start" to "0", "X-Plex-Container-Size" to "1000").items.mapNotNull(::photo).filter { it.kind == PhotoKind.FOLDER }

    override suspend fun photos(library: String, folder: String?, query: PhotoQuery, start: Int, limit: Int): Slice<Photo> {
        val by = when (query.sort) { PhotoSort.TAKEN -> "originallyAvailableAt"; PhotoSort.ADDED -> "addedAt"; PhotoSort.NAME -> "titleSort" }
        val box = server.get(
            "library/sections/$library/all", "type" to when (query.show) { PhotoShow.ALL -> "13,12"; PhotoShow.PHOTOS -> "13"; PhotoShow.CLIPS -> "12" }, "sort" to if (query.shuffled) "random" else if (query.ascending) by else "$by:desc",
            // Everything under the library, and not only what lies beside the folders.
            "parent" to folder, "clusterZoomLevel" to "1".takeIf { folder == null }, "includeGeolocation" to "1", "userRating" to "10".takeIf { query.favorites },
            "originallyAvailableAt>" to query.from, "originallyAvailableAt<" to query.to?.let { "${LocalDate.parse(it).plusDays(1)}" }, "X-Plex-Container-Start" to "$start", "X-Plex-Container-Size" to "$limit",
        )
        return Slice(box.items.mapNotNull(::photo).filter { it.kind != PhotoKind.FOLDER }, box.totalSize ?: box.items.size)
    }
    override suspend fun years(library: String) = server.get("library/sections/$library/year", "type" to "13").folders.mapNotNull { it.key?.toIntOrNull() }
    /** The camera is only told on the photo itself. */
    override suspend fun details(photo: Photo): PhotoDetails {
        if (photo.kind != PhotoKind.PHOTO) return photo.details
        val item = server.item(photo.id)
        return details(item, photo.details.takenAt?.toLocalDate()).let { it.copy(width = it.width ?: photo.details.width, height = it.height ?: photo.details.height, latitude = it.latitude ?: photo.details.latitude, longitude = it.longitude ?: photo.details.longitude) }
    }
}
