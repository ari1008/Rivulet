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

/**
 * Gives each channel the guide's channels it could be, best first: by its id, by a name, then as a station. A station of
 * another country never matches.
 */
class GuideMatcher(private val names: Map<String, List<String>>) {
    private class Entry(val rank: Int, val id: String)

    private val byLowerId = names.keys.associateBy { it.lowercase(Locale.ROOT) }
    private val byName = HashMap<String, Entry>()
    private val byStation = HashMap<String, MutableList<Entry>>()
    /** By country and by the place viewers know, for stations two lists name differently: "BBC 1" and "BBC One". */
    private val byPlace = HashMap<String, MutableList<Entry>>()
    private val countries = names.keys.associateWith(ChannelName::countryOfGuideId)

    init {
        for ((id, shown) in names) {
            val country = countries[id]
            shown.forEachIndexed { rank, name ->
                val squeezed = squeezed(name)
                if (squeezed.isNotEmpty() && (byName[squeezed]?.rank ?: Int.MAX_VALUE) > rank) byName[squeezed] = Entry(rank, id)
                note(ChannelName(name), Entry(rank, id), country)
            }
            // Ids carry a station too ("LEquipe21.fr"), read after every name.
            note(ChannelName(if (country != null) id.substringBeforeLast('.') else id), Entry(Int.MAX_VALUE, id), country)
        }
        for (list in byStation.values) list.sortBy { it.rank }
        for (list in byPlace.values) list.sortBy { it.rank }
    }

    private fun note(name: ChannelName, entry: Entry, ofGuide: String?) {
        if (name.station.isEmpty()) return
        byStation.getOrPut(name.station) { ArrayList(1) } += entry
        val country = ofGuide ?: name.country
        // A guide that names no country: wherever a list knows the station.
        val places = if (country != null) listOf(country) else CountryOrder.countries.filter { CountryOrder.of(it).has(name.station) }
        for (place in places) byPlace.getOrPut(place(name.station, place)) { ArrayList(1) } += entry
    }

    private fun place(station: String, country: String) = "$country|${CountryOrder.of(country).key(station)}"
    private fun squeezed(name: String) = plain(name).filter { it.isLetterOrDigit() }

    /** [country] is what is known of the channel besides its names. */
    fun ids(wanted: List<String>, country: String? = null): List<String> {
        val found = LinkedHashSet<String>()
        wanted.filterTo(found) { it in names }
        wanted.mapNotNullTo(found) { byLowerId[it.lowercase(Locale.ROOT)] }
        val read = wanted.map(::ChannelName)
        val from = read.firstNotNullOfOrNull { it.country } ?: wanted.firstNotNullOfOrNull(ChannelName::countryOfGuideId) ?: country
        fun fits(id: String) = from == null || countries[id] == null || countries[id] == from
        wanted.mapNotNullTo(found) { name -> byName[squeezed(name)]?.id?.takeIf(::fits) }
        for (name in read) {
            if (name.station.isEmpty()) continue
            val same = byStation[name.station].orEmpty().map { it.id }
            if (from != null) {
                same.filterTo(found) { countries[it] == from }
                same.filterTo(found) { countries[it] == null }
                byPlace[place(name.station, from)]?.mapTo(found) { it.id }
            } else if (same.mapTo(HashSet()) { countries[it] }.size == 1) {
                // With no country to go by, a name that exists in several would be a guess.
                found += same
            }
        }
        return found.toList()
    }
}
