// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.subtitles

import java.util.Locale

object Languages {
    /** What the search can be asked for besides the person's own language. */
    val common = "en fr es de it pt nl pl ru uk tr ar he el ro hu cs sv no da fi ja ko zh vi th id hi".split(' ')
    private val BIBLIOGRAPHIC = mapOf("fre" to "fr", "ger" to "de", "dut" to "nl", "gre" to "el", "chi" to "zh", "cze" to "cs", "rum" to "ro", "slo" to "sk", "per" to "fa", "ice" to "is")
    /** Java keeps the old codes of these. */
    private val RENAMED = mapOf("iw" to "he", "in" to "id", "ji" to "yi", "nb" to "no")
    private val byIso3 by lazy { Locale.getISOLanguages().associateBy { runCatching { Locale(it).isO3Language }.getOrDefault("") } }

    /** The device's, then English. */
    fun preferred(): List<String> = listOf(alpha2(Locale.getDefault().language) ?: "en", "en").distinct()

    /** "fr" is "french". */
    fun english(code: String): String = Locale(code).getDisplayLanguage(Locale.ENGLISH).lowercase()

    /** "FR", "fra", "fre", "French" and "fr-CA" are "fr". */
    fun alpha2(name: String?): String? {
        val lower = name?.lowercase()?.ifEmpty { null } ?: return null
        common.firstOrNull { english(it) == lower }?.let { return it }
        val code = lower.takeWhile(Char::isLetter)
        val short = when (code.length) { 2 -> code; 3 -> BIBLIOGRAPHIC[code] ?: byIso3[code]; else -> null } ?: return null
        return RENAMED[short] ?: short
    }

    /** As the person's device names it. */
    fun display(code: String): String = Locale(code).displayLanguage.replaceFirstChar { it.titlecase() }

    /** From "Movie.fr.srt" or "Movie.French.forced.srt". */
    fun inFileName(name: String): String? {
        val parts = name.substringBeforeLast('.').lowercase().split(Regex("[^\\p{L}]+")).filter { it.isNotEmpty() }
        val last = parts.lastOrNull { it !in MARKS }?.takeIf { parts.size > 1 } ?: return null
        return common.firstOrNull { it == last || english(it) == last } ?: last.takeIf { it.length == 3 }?.let { BIBLIOGRAPHIC[it] ?: byIso3[it] }?.takeIf { it in common }
    }

    private val MARKS = setOf("forced", "sdh", "cc", "hi", "full", "default")
}
