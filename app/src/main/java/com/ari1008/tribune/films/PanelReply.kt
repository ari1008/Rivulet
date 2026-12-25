// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.films

import com.ari1008.tribune.live.LiveError
import com.ari1008.tribune.live.XtreamReply
import com.ari1008.tribune.live.XtreamReply.number
import com.ari1008.tribune.live.XtreamReply.text
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.io.InputStream

/** A film or a series, as the panel's list gives it. */
data class PanelTitle(
    val id: String, val name: String,
    /** Without the country or language a panel puts in front: "FR - Dune" is sorted at D. */
    val sortName: String,
    val year: Int?, val poster: String?, val backdrop: String?, val rating: Double?, val added: Long,
    val folders: List<String>, val container: String?, val isAdult: Boolean,
)

data class PanelAbout(
    val overview: String? = null, val poster: String? = null, val backdrop: String? = null, val year: Int? = null,
    val ageRating: String? = null, val rating: Double? = null, val genres: List<String> = emptyList(),
    val cast: List<String> = emptyList(), val directors: List<String> = emptyList(), val tmdb: Int? = null,
)

data class PanelFile(val container: String?, val durationMs: Long, val height: Int?)
data class PanelFilm(val about: PanelAbout, val file: PanelFile)
data class PanelSeason(val number: Int, val name: String?, val poster: String?)
data class PanelEpisode(val id: String, val season: Int, val number: Int, val title: String?, val overview: String?, val still: String?, val file: PanelFile)
data class PanelSeries(val about: PanelAbout, val seasons: List<PanelSeason>, val episodes: List<PanelEpisode>)

/** What a panel answers for films and series. As for the channels, numbers and strings are mixed, and an empty reply may be `[]`. */
object PanelReply {
    /** One title at a time: a list can hold 60,000. Cut short, it is an error: the list is whole or it is not. */
    fun titles(input: InputStream, ofSeries: Boolean, add: (PanelTitle) -> Unit) {
        try { for (entry in XtreamReply.entries(input)) title(entry, ofSeries)?.let(add) } catch (_: SerializationException) { throw LiveError.NotAList() }
    }

    fun title(raw: JsonObject, ofSeries: Boolean): PanelTitle? {
        val id = raw.text(if (ofSeries) "series_id" else "stream_id") ?: return null
        val written = raw.text("name") ?: raw.text("title") ?: return null
        if (XtreamReply.isHeading(written)) return null
        val (name, year) = splitYear(written)
        val folders = listOfNotNull(raw.text("category_id")) + (raw["category_ids"] as? JsonArray).orEmpty().mapNotNull(::word)
        return PanelTitle(
            id, name, withoutTag(name), year(raw.text("year")) ?: released(raw) ?: year,
            picture(raw[if (ofSeries) "cover" else "stream_icon"]), picture(raw["backdrop_path"]), rating(raw),
            raw.number(if (ofSeries) "last_modified" else "added") ?: 0, folders.distinct(), raw.text("container_extension"), raw.number("is_adult") == 1L,
        )
    }

    fun film(reply: String): PanelFilm {
        val root = XtreamReply.root(reply) ?: return PanelFilm(PanelAbout(), PanelFile(null, 0, null))
        val info = root["info"] as? JsonObject ?: JsonObject(emptyMap())
        return PanelFilm(about(info), file(info, (root["movie_data"] as? JsonObject)?.text("container_extension")))
    }

    fun series(reply: String): PanelSeries {
        val root = XtreamReply.root(reply) ?: return PanelSeries(PanelAbout(), emptyList(), emptyList())
        val episodes = episodes(root["episodes"])
        val described = (root["seasons"] as? JsonArray).orEmpty().filterIsInstance<JsonObject>().associateBy { it.number("season_number")?.toInt() }
        // Only seasons with something to play: panels describe the ones they lack too.
        val seasons = episodes.map { it.season }.distinct().map { number ->
            val raw = described[number]
            PanelSeason(number, raw?.text("name"), raw?.let { picture(it["cover_big"]) ?: picture(it["cover"]) })
        }
        return PanelSeries(about(root["info"] as? JsonObject ?: JsonObject(emptyMap())), seasons, episodes)
    }

    /** A list of episodes under each season's number, or a list of those lists. */
    private fun episodes(json: JsonElement?): List<PanelEpisode> {
        val groups = when (json) {
            is JsonObject -> json.map { (season, list) -> season.toIntOrNull() to list }
            is JsonArray -> json.map { null to it }
            else -> emptyList()
        }
        return groups.flatMap { (season, list) ->
            (list as? JsonArray).orEmpty().filterIsInstance<JsonObject>().mapIndexedNotNull { i, raw ->
                val info = raw["info"] as? JsonObject ?: JsonObject(emptyMap())
                PanelEpisode(
                    raw.text("id") ?: return@mapIndexedNotNull null, raw.number("season")?.toInt() ?: season ?: 1, raw.number("episode_num")?.toInt() ?: (i + 1),
                    raw.text("title"), info.text("plot") ?: info.text("overview"), picture(info["movie_image"]) ?: picture(info["cover_big"]), file(info, raw.text("container_extension")),
                )
            }
        }.distinctBy { it.id }.sortedWith(compareBy({ it.season }, { it.number }))
    }

    private fun about(info: JsonObject) = PanelAbout(
        info.text("plot") ?: info.text("description"), picture(info["cover_big"]) ?: picture(info["movie_image"]) ?: picture(info["cover"]),
        picture(info["backdrop_path"]), released(info), info.text("mpaa_rating") ?: info.text("age"), rating(info),
        names(info.text("genre"), ',', '/'), names(info.text("cast") ?: info.text("actors"), ','), names(info.text("director"), ','),
        (info.number("tmdb_id") ?: info.number("tmdb"))?.toInt()?.takeIf { it > 0 },
    )

    private fun file(info: JsonObject, container: String?): PanelFile {
        val video = info["video"] as? JsonObject
        val height = video?.let { maxOf(it.number("height") ?: 0, (it.number("width") ?: 0) * 9 / 16) }?.toInt()?.takeIf { it > 0 }
        return PanelFile(container, duration(info), height)
    }

    // Fields

    private val YEAR_AT_END = Regex("^(.*\\S)\\s*\\((\\d{4})\\)$")
    private val CODE = Regex("S\\d{1,2}\\s?E\\d{1,4}", RegexOption.IGNORE_CASE)

    /** "Dune (2021)" as a name and a year. */
    fun splitYear(name: String): Pair<String, Int?> {
        val found = YEAR_AT_END.find(name) ?: return name to null
        val year = year(found.groupValues[2]) ?: return name to null
        return found.groupValues[1] to year
    }

    /** "FR - Dune" and "|FR| Dune" are "Dune": what a panel puts in front is short and in capitals. */
    fun withoutTag(name: String): String {
        val start = name.take(12)
        val end = start.lastIndexOf('|').takeIf { it >= 0 }?.plus(1) ?: start.indexOf(" - ").takeIf { it >= 0 }?.plus(3) ?: return name
        val tag = name.take(end)
        val rest = name.substring(end).trim()
        return if (rest.isNotEmpty() && tag.any(Char::isUpperCase) && tag.none(Char::isLowerCase)) rest else name
    }

    /** "FR - Dark - S01E02 - Lies" is "Lies". Null when a panel only gives the number. */
    fun episodeName(title: String?): String? {
        val code = CODE.find(title ?: return null) ?: return title
        return title.substring(code.range.last + 1).trim { it.isWhitespace() || it in "-:|." }.ifEmpty { null }
    }

    private fun word(value: JsonElement?): String? = (value as? JsonPrimitive)?.contentOrNull?.trim()?.ifEmpty { null }
    private fun year(text: String?): Int? = text?.take(4)?.toIntOrNull()?.takeIf { it in 1880..2100 }
    /** Each panel's spelling of the same field. */
    private fun released(raw: JsonObject): Int? = listOf("releasedate", "releaseDate", "release_date", "air_date").firstNotNullOfOrNull { year(raw.text(it)) }
    private fun rating(raw: JsonObject): Double? = raw.text("rating")?.toDoubleOrNull()?.takeIf { it > 0 && it <= 10 }
    /** The address of a picture, or the first of a list of them. */
    private fun picture(value: JsonElement?): String? =
        (if (value is JsonArray) value.firstNotNullOfOrNull(::word) else word(value))?.takeIf { it.startsWith("http", ignoreCase = true) }
    private fun names(text: String?, vararg between: Char): List<String> = text.orEmpty().split(*between).map { it.trim() }.filter { it.isNotEmpty() }.distinct()

    /** Seconds, or a clock's "01:52:10". */
    private fun duration(info: JsonObject): Long {
        info.text("duration_secs")?.toDoubleOrNull()?.takeIf { it > 0 }?.let { return (it * 1000).toLong() }
        val clock = info.text("duration").orEmpty().split(':').map { it.toLongOrNull() ?: return 0 }
        return if (clock.size == 3) (clock[0] * 3600 + clock[1] * 60 + clock[2]) * 1000 else 0
    }
}
