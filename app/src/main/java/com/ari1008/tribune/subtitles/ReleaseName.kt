// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.subtitles

/** What a file or subtitle name says of its release. Two releases from the same origin, with the same cut, share their timing. */
class ReleaseName(written: String) {
    enum class Origin { DISC, WEB, TV, DVD, CINEMA }
    data class Episode(val season: Int, val number: Int)

    private val name = written.replace("'", "").let { if (it.substringAfterLast('.', "").lowercase() in FILE_TYPES) it.substringBeforeLast('.') else it }
    /** The name without punctuation, for telling whether two are the same. */
    val words: List<String> = name.lowercase().split(NOT_A_WORD).filter { it.isNotEmpty() }
    /** The last one said is the release's: a title can hold the word "web". */
    val origin: Origin? = words.lastOrNull { it in ORIGINS }?.let(ORIGINS::get)
    /** The streaming service a web release came from. */
    val service: String? = words.firstOrNull { it in SERVICES }
    /** What makes the film longer or shorter. */
    val cuts: Set<String> = words.filter { it in CUTS }.toSet()
    val episodes: Set<Episode> = episodes(name)
    /** The word after the last hyphen, or the whole name when it is a single word. */
    val group: String? = when {
        words.size == 1 -> words[0]
        '-' in name -> name.substringAfterLast('-').lowercase().takeWhile(Char::isLetterOrDigit)
        else -> null
    }?.takeIf { it.length > 1 && it !in ORIGINS && it !in NOT_GROUPS && !it.all(Char::isDigit) && !MARK.matches(it) }

    companion object {
        private val NOT_A_WORD = Regex("[^\\p{L}\\p{N}]+")
        private val MARK = Regex("s\\d+e\\d+|\\d+p")
        private val NOT_GROUPS = setOf("dl", "ray", "rip")
        private val SERVICES = setOf("amzn", "nf", "dsnp", "hmax", "atvp", "hulu", "pcok", "itunes")
        private val CUTS = setOf("extended", "unrated", "theatrical", "directors", "imax", "uncut", "remastered", "redux")
        private val FILE_TYPES = setOf("mkv", "mp4", "m4v", "avi", "ts", "m2ts", "mov", "wmv", "webm", "srt", "ass", "ssa", "vtt", "sub", "zip")
        private val ORIGINS = mapOf(
            Origin.DISC to "bluray blu bdrip brrip bdremux bd uhd remux hddvd",
            Origin.WEB to "web webdl webrip webhd amzn nf dsnp hmax atvp hulu pcok itunes",
            Origin.TV to "hdtv pdtv dsr tvrip hdtvrip",
            Origin.DVD to "dvdrip dvd dvdr dvdscr dvd5 dvd9",
            Origin.CINEMA to "cam hdcam telesync hdts telecine hdtc",
        ).flatMap { (origin, words) -> words.split(' ').map { it to origin } }.toMap()
        private val SEASON = Regex("s(\\d{1,2})[ ._]?((?:e\\d{1,3}[-._ ]?)+)", RegexOption.IGNORE_CASE)
        private val CROSS = Regex("(?:^|[^0-9A-Za-z])(\\d{1,2})x(\\d{2,3})(?![0-9])")
        private val NUMBER = Regex("\\d+")

        /** "S01E02", "S01E02E03" and "1x02". */
        fun episodes(name: String): Set<Episode> {
            val found = SEASON.findAll(name).flatMap { m -> NUMBER.findAll(m.groupValues[2]).map { Episode(m.groupValues[1].toInt(), it.value.toInt()) } }.toSet()
            return found.ifEmpty { CROSS.find(name)?.let { setOf(Episode(it.groupValues[1].toInt(), it.groupValues[2].toInt())) }.orEmpty() }
        }
    }
}
