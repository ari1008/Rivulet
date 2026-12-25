// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.catalog.CatalogEntry
import com.ari1008.tribune.catalog.CountryName
import com.ari1008.tribune.catalog.Credit
import com.ari1008.tribune.catalog.CreditJob
import com.ari1008.tribune.catalog.CreditedPerson
import kotlinx.serialization.Serializable

/** [SONG] is a downloaded song; [MUSIC] and [PHOTOS] are only ever libraries. */
enum class Kind { MOVIE, SERIES, SEASON, EPISODE, VIDEO, SONG, MUSIC, PHOTOS }

/** A picture. A server draws its own at the size asked for; any other comes as it is. It needs no token, and a stale one would break it. */
@Serializable
data class Picture(val address: String, val isSized: Boolean = false) {
    fun sized(width: Int): String = if (isSized) "$address${if ('?' in address) '&' else '?'}MaxWidth=$width&Quality=90" else address
}

data class Library(val id: String, val name: String, val kind: Kind)

/** A film, series, season or episode, as every screen shows it. */
@Serializable
data class Title(
    val id: String,
    val kind: Kind,
    val name: String,
    val seriesId: String? = null,
    val seriesName: String? = null,
    val seasonId: String? = null,
    val seasonNumber: Int? = null,
    val number: Int? = null,
    val overview: String? = null,
    val year: Int? = null,
    val ageRating: String? = null,
    val score: Double? = null,
    val genres: List<String> = emptyList(),
    val seasonCount: Int? = null,
    val runtimeMs: Long = 0,
    val positionMs: Long = 0,
    val played: Boolean = false,
    val favorite: Boolean = false,
    val poster: Picture? = null,
    val backdrop: Picture? = null,
    /** An episode's own still, or a film's wide picture. */
    val still: Picture? = null,
    val logo: Picture? = null,
    /** A downloaded song, which has an artist and an album that a title has no place for. */
    val song: Song? = null,
) {
    /** The name a card shows: the series', for an episode. */
    val headline get() = if (kind == Kind.EPISODE) seriesName ?: name else name
    val progress: Float get() = if (runtimeMs > 0) (positionMs.toFloat() / runtimeMs).coerceIn(0f, 1f) else 0f
    val remainingMs get() = (runtimeMs - positionMs).coerceAtLeast(0)
}

data class Person(val id: String, val name: String, val role: String?, val picture: Picture?)

/** One version of a title: some servers keep the same film in 4K and in HD. */
data class Version(val id: String, val name: String, val height: Int?, val hdr: Boolean) {
    val quality: String? get() = when {
        height == null -> null
        height > 1100 -> "4K"
        height > 700 -> if (height > 800) "1080p" else "720p"
        else -> "SD"
    }
}

data class TitleDetail(
    val title: Title, val people: List<Person>, val versions: List<Version>,
    /** Names alone, when the source has nothing else of these people. */
    val cast: List<String> = emptyList(), val directors: List<String> = emptyList(),
)
@Serializable data class SkipRange(val startMs: Long, val endMs: Long, val isCredits: Boolean)

class TitleMapper(private val client: EmbyClient) {
    private fun picture(itemId: String?, type: String, tag: String?): Picture? {
        if (itemId == null || tag == null) return null
        return Picture(client.url("Items/$itemId/Images/$type", listOf("Tag" to tag)).toString(), isSized = true)
    }

    fun library(view: EmbyItem): Library? = when (view.collectionType) {
        "movies" -> Library(view.id, view.name, Kind.MOVIE)
        "tvshows" -> Library(view.id, view.name, Kind.SERIES)
        null, "", "homevideos", "musicvideos" -> Library(view.id, view.name, Kind.VIDEO)
        else -> null
    }

    fun title(item: EmbyItem): Title {
        val kind = when (item.type) {
            "Movie" -> Kind.MOVIE
            "Series" -> Kind.SERIES
            "Season" -> Kind.SEASON
            "Episode" -> Kind.EPISODE
            else -> Kind.VIDEO
        }
        val primary = picture(item.id, "Primary", item.imageTags?.get("Primary"))
        val seriesPoster = picture(item.seriesId, "Primary", item.seriesPrimaryImageTag)
        val backdrop = picture(item.id, "Backdrop", item.backdropImageTags?.firstOrNull())
            ?: picture(item.parentBackdropItemId, "Backdrop", item.parentBackdropImageTags?.firstOrNull())
        return Title(
            id = item.id, kind = kind, name = item.name,
            seriesId = item.seriesId, seriesName = item.seriesName, seasonId = item.seasonId,
            seasonNumber = if (kind == Kind.SEASON) item.indexNumber else item.parentIndexNumber,
            number = item.indexNumber, overview = item.overview, year = item.productionYear, ageRating = item.officialRating,
            score = item.communityRating, genres = item.genres.orEmpty(), seasonCount = item.childCount?.takeIf { kind == Kind.SERIES },
            runtimeMs = (item.runTimeTicks ?: 0) / TICKS_PER_MS,
            positionMs = (item.userData?.playbackPositionTicks ?: 0) / TICKS_PER_MS,
            played = item.userData?.played ?: false, favorite = item.userData?.isFavorite ?: false,
            poster = if (kind == Kind.EPISODE) seriesPoster ?: primary else primary ?: seriesPoster,
            backdrop = backdrop,
            still = if (kind == Kind.EPISODE) primary ?: backdrop else picture(item.id, "Thumb", item.imageTags?.get("Thumb")) ?: backdrop,
            logo = picture(item.id, "Logo", item.imageTags?.get("Logo")) ?: picture(item.parentLogoItemId, "Logo", item.parentLogoImageTag),
        )
    }

    /** A title as the whole library is read: light, since there can be tens of thousands. */
    fun entry(item: EmbyItem): CatalogEntry = CatalogEntry(
        title(item).copy(overview = null, still = null, logo = null),
        CatalogEntry.capped(item.people.orEmpty().mapNotNull { p ->
            Credit(CreditedPerson(p.id ?: return@mapNotNull null, p.name ?: return@mapNotNull null, picture(p.id, "Primary", p.primaryImageTag)), CreditJob.of(p.type) ?: return@mapNotNull null)
        }),
        item.studios.orEmpty().mapNotNull { it.name?.ifBlank { null } }, item.productionLocations.orEmpty().mapNotNull(CountryName::code).distinct(), Ids.of(item.providerIds),
    )

    fun detail(item: EmbyItem) = TitleDetail(
        title(item),
        item.people.orEmpty().filter { it.type == "Actor" || it.type == "Director" || it.type == "GuestStar" }.mapNotNull { p ->
            Person(p.id ?: return@mapNotNull null, p.name ?: return@mapNotNull null, p.role?.ifBlank { null }, picture(p.id, "Primary", p.primaryImageTag))
        }.distinctBy { it.id },
        item.mediaSources.orEmpty().mapNotNull { source ->
            val video = source.mediaStreams.firstOrNull { it.type == "Video" }
            // A wide film is 1920x800: the width says more than the height.
            val height = video?.let { maxOf(it.height ?: 0, (it.width ?: 0) * 9 / 16) }?.takeIf { it > 0 }
            Version(source.id ?: return@mapNotNull null, source.name.orEmpty(), height, (video?.extendedVideoType ?: video?.videoRangeType).orEmpty().lowercase() !in setOf("", "none", "sdr", "unknown"))
        },
    )

    /** Jellyfin tells both ends of each. A recap is skipped like an intro. */
    fun skips(segments: Segments): List<SkipRange> = segments.items.filter { it.type in setOf("Intro", "Recap", "Outro") && it.endTicks > it.startTicks }
        .map { SkipRange(it.startTicks / TICKS_PER_MS, it.endTicks / TICKS_PER_MS, it.type == "Outro") }.sortedBy { it.startMs }

    /** Only marked chapters count. An intro ends at its own end mark; the credits run to the end. */
    fun skips(item: EmbyItem): List<SkipRange> {
        val marks = item.chapters.orEmpty().sortedBy { it.startPositionTicks }
        return marks.mapNotNull { mark ->
            val start = mark.startPositionTicks / TICKS_PER_MS
            when (mark.markerType) {
                "IntroStart" -> marks.firstOrNull { it.markerType == "IntroEnd" && it.startPositionTicks > mark.startPositionTicks }
                    ?.let { SkipRange(start, it.startPositionTicks / TICKS_PER_MS, false) }
                "CreditsStart" -> item.runTimeTicks?.let { it / TICKS_PER_MS }?.takeIf { it > start }?.let { SkipRange(start, it, true) }
                else -> null
            }
        }
    }
}
