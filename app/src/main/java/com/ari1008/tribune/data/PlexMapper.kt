// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.catalog.CatalogEntry
import com.ari1008.tribune.catalog.CountryName
import com.ari1008.tribune.catalog.Credit
import com.ari1008.tribune.catalog.CreditJob
import com.ari1008.tribune.catalog.CreditedPerson

/** Plex's words put into the app's own. */
object PlexMapper {
    /** Plex mixes its own pictures with addresses on other machines. */
    fun picture(path: String?): Picture? = when {
        path.isNullOrEmpty() -> null
        "://" in path -> Picture(path)
        else -> Picture(PlexRoute.address(path), isSized = true)
    }

    fun library(folder: PlexFolder): Library? {
        val key = folder.key ?: return null
        return when (folder.type) {
            // Home videos are a film library that looks nothing up.
            "movie" -> Library(key, folder.title.orEmpty(), if (folder.agent == "com.plexapp.agents.none" || folder.agent == "tv.plex.agents.none") Kind.VIDEO else Kind.MOVIE)
            "show" -> Library(key, folder.title.orEmpty(), Kind.SERIES)
            else -> null
        }
    }

    fun title(item: PlexItem): Title? {
        val id = item.ratingKey ?: return null
        val kind = when (item.type) { "movie" -> Kind.MOVIE; "show" -> Kind.SERIES; "season" -> Kind.SEASON; "episode" -> Kind.EPISODE; else -> Kind.VIDEO }
        val isEpisode = kind == Kind.EPISODE
        val backdrop = picture(item.art ?: item.grandparentArt)
        return Title(
            id = id, kind = kind, name = item.title,
            seriesId = if (isEpisode) item.grandparentRatingKey else item.parentRatingKey, seriesName = if (isEpisode) item.grandparentTitle else item.parentTitle,
            seasonId = item.parentRatingKey.takeIf { isEpisode }, seasonNumber = if (isEpisode) item.parentIndex else item.index.takeIf { kind == Kind.SEASON },
            number = item.index, overview = item.summary?.ifEmpty { null }, year = item.year, ageRating = item.contentRating?.substringAfter('/'),
            score = item.audienceRating ?: item.rating, genres = item.genres.mapNotNull { it.tag }, seasonCount = item.childCount?.takeIf { kind == Kind.SERIES },
            runtimeMs = item.duration ?: 0, positionMs = item.viewOffset ?: 0,
            // On a series the views are counted by episode.
            played = item.leafCount?.takeIf { kind == Kind.SERIES || kind == Kind.SEASON }?.let { it > 0 && (item.viewedLeafCount ?: 0) >= it } ?: ((item.viewCount ?: 0) > 0),
            favorite = (item.userRating ?: 0.0) > LIKED,
            poster = picture(if (isEpisode) item.grandparentThumb ?: item.parentThumb ?: item.thumb else item.thumb ?: item.parentThumb),
            backdrop = backdrop, still = if (isEpisode) picture(item.thumb) ?: backdrop else backdrop,
            logo = picture(item.images.firstOrNull { it.type == "clearLogo" }?.url),
        )
    }

    fun ids(item: PlexItem): Ids = Ids.of(item.guids.mapNotNull { it.id }.filter { "://" in it }.associate { it.substringBefore("://") to it.substringAfter("://") })

    private fun person(tag: PlexTag, job: String): Person? {
        val name = tag.tag ?: return null
        // A list names people without their number: the name finds it again.
        return Person(tag.filter ?: "$job=${tag.id ?: name}", name, tag.role?.ifBlank { null }, picture(tag.thumb))
    }

    fun entry(item: PlexItem): CatalogEntry? {
        fun credits(tags: List<PlexTag>, name: String, job: CreditJob) = tags.mapNotNull { t -> person(t, name)?.let { Credit(CreditedPerson(it.id, it.name, it.picture), job) } }
        return CatalogEntry(
            (title(item) ?: return null).copy(overview = null, still = null, logo = null),
            CatalogEntry.capped(credits(item.roles, "actor", CreditJob.ACTOR) + credits(item.directors, "director", CreditJob.DIRECTOR) + credits(item.writers, "writer", CreditJob.WRITER)),
            listOfNotNull(item.studio?.ifBlank { null }), item.countries.mapNotNull { it.tag?.let(CountryName::code) }.distinct(), ids(item),
        )
    }

    fun detail(item: PlexItem): TitleDetail? = TitleDetail(
        title(item) ?: return null,
        (item.roles.mapNotNull { person(it, "actor") } + item.directors.mapNotNull { person(it, "director") }).distinctBy { it.id },
        item.media.mapNotNull { media ->
            val video = media.parts.firstOrNull()?.streams?.firstOrNull { it.streamType == 1 }
            val height = maxOf(media.height ?: 0, (media.width ?: 0) * 9 / 16).takeIf { it > 0 }
            Version(media.id ?: return@mapNotNull null, name(media), height, video?.range != null)
        },
    )
    private fun name(media: PlexMedia) = media.title?.ifBlank { null } ?: media.parts.firstOrNull()?.file?.substringAfterLast('/')?.substringAfterLast('\\').orEmpty()

    /** Adverts are skipped like an intro. */
    fun skips(item: PlexItem): List<SkipRange> = item.markers.filter { it.type in setOf("intro", "commercial", "credits") && it.endTimeOffset > it.startTimeOffset }
        .map { SkipRange(it.startTimeOffset, it.endTimeOffset, it.type == "credits") }.sortedBy { it.startMs }

    private val PlexStream.range get() = when { isDolbyVision -> "DOVI"; colorTrc == "smpte2084" -> "HDR10"; colorTrc == "arib-std-b67" -> "HLG"; else -> null }

    fun source(item: PlexItem, media: PlexMedia): EmbySource {
        val part = media.parts.firstOrNull()
        val streams = part?.streams.orEmpty()
        return EmbySource(
            id = media.id, itemId = item.ratingKey, name = name(media), container = part?.container ?: media.container, path = part?.file, size = part?.size,
            bitrate = media.bitrate?.times(1000), runTimeTicks = (part?.duration ?: media.duration ?: item.duration)?.times(TICKS_PER_MS),
            mediaStreams = streams.mapNotNull { stream ->
                EmbyStream(
                    index = stream.id, type = when (stream.streamType) { 1 -> "Video"; 2 -> "Audio"; 3 -> "Subtitle"; else -> return@mapNotNull null },
                    codec = stream.codec?.lowercase()?.let { if (it == "dca") "dts" else it }, language = stream.languageCode ?: stream.languageTag, title = stream.title,
                    displayTitle = stream.extendedDisplayTitle ?: stream.displayTitle, isDefault = stream.isDefault, isForced = stream.isForced,
                    isExternal = stream.streamType == 3 && stream.key != null, isTextSubtitleStream = stream.streamType == 3 && stream.codec?.lowercase() in TEXTS,
                    width = stream.width, height = stream.height, channels = stream.channels, realFrameRate = stream.frameRate, videoRangeType = stream.range,
                )
            },
            defaultAudioStreamIndex = streams.filter { it.streamType == 2 }.let { all -> all.firstOrNull { it.isSelected } ?: all.firstOrNull { it.isDefault } }?.id,
            defaultSubtitleStreamIndex = streams.firstOrNull { it.streamType == 3 && it.isSelected }?.id,
        )
    }

    /** Plex has stars, no favourites: more than three stars out of five is one. */
    const val LIKED = 6.0
    private val TEXTS = setOf("srt", "subrip", "ass", "ssa", "vtt", "webvtt", "mov_text", "tx3g")
}
