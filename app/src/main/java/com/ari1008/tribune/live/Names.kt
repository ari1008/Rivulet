// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import java.text.Normalizer
import java.util.Locale

private val MARKS = Regex("\\p{Mn}+")

/** Small letters without accents, for comparing names. */
fun plain(text: String): String = MARKS.replace(Normalizer.normalize(text, Normalizer.Form.NFD), "").lowercase(Locale.ROOT)

/** Finds pornography by its folder's name, never by an age rating. "Young Adult" and "Adult Swim" are not it. */
object AdultContent {
    private val WORDS = setOf(
        "adult", "adults", "adulte", "adultes", "adulto", "adultos", "adulti", "erwachsene", "yetiskin",
        "xxx", "hentai", "brazzers", "dorcel", "playboy", "penthouse",
    )
    private val BEGINNINGS = listOf("porn", "erotic", "erotik", "erotiq")
    private val EXCUSED_BEFORE = setOf("young", "jeune", "jeunes", "no", "non", "not", "sans", "hors", "without")
    private val EXCUSED_AFTER = setOf("swim", "animation")
    private val SPLIT = Regex("[^\\p{L}\\p{N}]+")

    fun isNamed(name: String): Boolean {
        val parts = plain(name).split(SPLIT).filter { it.isNotEmpty() }
        parts.forEachIndexed { i, part ->
            if (BEGINNINGS.any(part::startsWith)) return true
            if (part in WORDS && parts.getOrNull(i - 1) !in EXCUSED_BEFORE && parts.getOrNull(i + 1) !in EXCUSED_AFTER) return true
        }
        return parts.size > 1 && parts.last() == "x" && parts[parts.size - 2] in setOf("film", "films", "movies", "vod")
    }
}

/** "FR: TF1 FHD" and the guide's "TF1.fr" are the same station: this reads both down to "tf1" and "fr". */
class StationName(name: String) {
    val country: String?
    val station: String

    init {
        val prefix = PREFIX.find(name)
        val text = if (prefix != null) name.substring(prefix.range.last + 1) else name
        country = prefix?.let { it.groupValues.drop(1).joinToString("").lowercase(Locale.ROOT) }
        station = plain(text).replace(BRACKETS, " ").split(' ', '-', '_', '|', '.', ':', '/').filter { it.isNotEmpty() && it !in QUALITY }
            .joinToString("") { word -> word.filter { it.isLetterOrDigit() || it == '+' } }
    }

    companion object {
        private val PREFIX = Regex("^\\s*(?:[|\\[(]\\s*([A-Za-z]{2,3})\\s*[|\\])]|([A-Za-z]{2,3})\\s*[:|]|([A-Za-z]{2})\\s+-\\s)\\s*")
        private val BRACKETS = Regex("[\\[(][^\\])]*[\\])]")
        private val QUALITY = setOf("hd", "fhd", "uhd", "sd", "4k", "8k", "hevc", "h265", "h264", "x265", "raw", "vip", "50fps", "60fps", "1080p", "720p", "576p", "1080", "720", "backup", "ᴴᴰ")
        private val COUNTRY_END = Regex("\\.([a-z]{2})$")

        fun withoutCountry(name: String): String = PREFIX.replaceFirst(name, "")
        fun countryOfGuideId(id: String): String? = COUNTRY_END.find(id.lowercase(Locale.ROOT))?.groupValues?.get(1)
    }
}

/** Gives each channel the guide's channels it could be, best first. A station of another country never matches. */
class GuideMatcher(private val names: Map<String, List<String>>) {
    private val byLowerId = names.keys.associateBy { it.lowercase(Locale.ROOT) }
    private val byName = HashMap<String, String>()
    private val byStation = HashMap<String, MutableList<String>>()

    init {
        for ((id, shown) in names) {
            val stem = if (StationName.countryOfGuideId(id) != null) id.dropLast(3) else id
            for (name in shown) byName.putIfAbsent(squeezed(name), id)
            for (name in shown + stem) StationName(name).station.takeIf { it.isNotEmpty() }?.let { station ->
                byStation.getOrPut(station) { ArrayList(1) }.let { if (id !in it) it += id }
            }
        }
    }

    private fun squeezed(name: String) = plain(name).filter { it.isLetterOrDigit() }

    fun ids(wanted: List<String>): List<String> {
        val found = LinkedHashSet<String>()
        wanted.filterTo(found) { it in names }
        wanted.mapNotNullTo(found) { byLowerId[it.lowercase(Locale.ROOT)] }
        wanted.mapNotNullTo(found) { byName[squeezed(it)] }
        val country = wanted.firstNotNullOfOrNull { StationName(it).country } ?: wanted.firstNotNullOfOrNull(StationName::countryOfGuideId)
        for (name in wanted) {
            val same = byStation[StationName(name).station] ?: continue
            if (country != null) {
                same.filterTo(found) { StationName.countryOfGuideId(it) == country }
                same.filterTo(found) { StationName.countryOfGuideId(it) == null }
            } else if (same.mapTo(HashSet()) { StationName.countryOfGuideId(it) }.size == 1) {
                // With no country to go by, a name that exists in several would be a guess.
                found += same
            }
        }
        return found.toList()
    }
}
