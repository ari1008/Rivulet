// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

/** The age a film's or series' rating asks for, whatever the country: "PG-13", "FR-12", "fr/Tous publics", "TV-MA", "12". */
object AgeRating {
    /** The ages a child's profile can be set to. */
    val CHOICES = listOf(6, 8, 10, 12, 14, 16)

    /** Null when there is no rating, or one not known: a child's profile then hides the title. */
    fun of(rating: String?): Int? {
        val text = rating?.trim()?.lowercase().orEmpty()
        if (text.isEmpty()) return null
        NAMED[text]?.let { return it }
        // "FR-12", "de/16", "GB-PG": a country, then what that country says.
        if (text.indexOfFirst { it in "-/:" } == 2 && NOT_COUNTRIES.none(text::startsWith)) return of(text.drop(3))
        val age = text.dropWhile { !it.isDigit() }.takeWhile { it.isDigit() }.toIntOrNull()?.takeIf { it <= 21 } ?: return null
        // "+12", "12A", "FSK 12", "moins de 12 ans", but not a stray number in a sentence.
        return age.takeIf { text.count { it.isLetter() } <= 1 || PREFIXES.any(text::startsWith) }
    }

    fun suits(rating: String?, age: Int) = of(rating)?.let { it <= age } ?: false

    private val NOT_COUNTRIES = listOf("pg", "tv", "nc")
    private val PREFIXES = listOf("fsk", "moins de", "interdit aux moins de", "déconseillé aux moins de", "from", "ab", "pegi")
    private val NAMED = mapOf(
        // United States
        "g" to 0, "pg" to 8, "pg-13" to 13, "r" to 17, "nc-17" to 18, "x" to 18, "xxx" to 18,
        "tv-y" to 0, "tv-y7" to 7, "tv-y7-fv" to 7, "tv-g" to 0, "tv-pg" to 8, "tv-14" to 14, "tv-ma" to 17,
        // France, Belgium, Spain, Italy, Portugal
        "u" to 0, "tp" to 0, "tous publics" to 0, "tout public" to 0, "tous publics avec avertissement" to 10, "al" to 0, "kt" to 0,
        "apta" to 0, "t" to 0, "todos los públicos" to 0, "vm14" to 14, "vm18" to 18, "m/3" to 3, "m/6" to 6, "m/12" to 12, "m/14" to 14, "m/16" to 16, "m/18" to 18,
        // United Kingdom, Ireland, Australia
        "uc" to 0, "12a" to 12, "15a" to 15, "r18" to 18, "m" to 15, "ma15+" to 15, "r18+" to 18, "x18+" to 18,
    )
}
