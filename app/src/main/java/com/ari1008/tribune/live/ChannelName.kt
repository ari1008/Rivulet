// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import java.text.Normalizer
import java.util.Locale

/** The picture quality a list writes in a channel's name. */
enum class Quality(val label: String) { SD("SD"), HD("HD"), FULL_HD("FHD"), ULTRA_HD("4K") }

/**
 * A channel's name taken apart: "FR: TF1 FHD" is the station "tf1", from France, in Full HD. Panels repeat one station
 * under many names, in several folders; [station] is what they share.
 */
class ChannelName(raw: String) {
    /** Small letters and digits, with no country, quality or accent. "+" stays as "plus": "Ligue 1+" is not "Ligue 1". */
    val station: String
    /** Its ISO code in small letters, when the name carries one. */
    val country: String?
    val quality: Quality?

    init {
        val text = whole(raw)
        val split = countryPrefix(text)
        var from = split?.first
        var best: Quality? = null
        val kept = ArrayList<String>(4)
        words(split?.second ?: text).forEachIndexed { i, word ->
            // The first word is always the station's, so "HD1" or a channel named "4K" keeps a name.
            val found = if (i > 0) QUALITIES[word] else null
            if (found != null) best = maxOf(best ?: found, found)
            else if (i == 0 || word !in ENCODINGS) kept += SPELLINGS[word] ?: word
        }
        if (from == null && kept.size > 1) SUFFIX_COUNTRIES[kept.last()]?.let { from = it; kept.removeAt(kept.lastIndex) }
        val joined = kept.joinToString("")
        station = ALIASES[joined] ?: joined
        country = from
        quality = best
    }

    companion object {
        /** A channel's name, read with the help of its folder: "ENF| GULLI" in "FR| ENFANTS" is French. */
        fun of(channel: Channel) = ChannelName(filed(channel.provided, channel.group))

        /** Some panels write a theme where the country goes. Gives the name with its folder's country there, when that is known. */
        fun filed(name: String, folder: String?): String {
            val (label, rest) = prefix(whole(name)) ?: return name
            if (folder == null || label !in LABELS) return name
            return "${countryPrefix(whole(folder))?.first ?: return name}|$rest"
        }

        /** The name as a person would write it: "FR| CANAL+ SPORT FHD ᴿᴬᵂ" is "CANAL+ SPORT". */
        fun title(raw: String): String {
            val text = FULL_HD.replace(whole(raw), "FHD")
            return withoutPrefix(text).split(SPACES).filter { it.isNotEmpty() }.filterIndexed { i, word ->
                if (i == 0) return@filterIndexed true
                val parts = words(word)
                parts.isEmpty() || !parts.all { it in QUALITIES || it in ENCODINGS }
            }.joinToString(" ")
        }

        /** Drops the mark a panel files its channels under, known ("FR:") or not ("SW|", "4K|"). */
        private fun withoutPrefix(text: String): String {
            if (text.startsWith("4K|", ignoreCase = true)) return text.drop(3)
            val (code, rest) = prefix(text) ?: return text
            if (rest.isBlank()) return text
            val isMark = code in PREFIX_COUNTRIES || code in LABELS ||
                (code.length <= 4 && text.dropWhile { !it.isLetter() }.drop(code.length).trimStart(' ').startsWith("|"))
            return if (isMark) rest else text
        }

        /** Superscripts, which panels like, become plain letters: "ᴴᴰ" is "HD". */
        private fun whole(text: String): String = if (text.all { it < '\u0080' }) text else Normalizer.normalize(text, Normalizer.Form.NFKC)

        /** Small letters with no accent; "+" is the word "plus". */
        internal fun words(text: String): List<String> {
            var t = plain(text)
            if ('+' in t) t = t.replace("+", " plus ")
            if ('&' in t) t = t.replace("&", " et ")
            if ("h.26" in t) t = t.replace("h.26", "h26")
            if (" fps" in t) t = t.replace(" fps", "fps")
            if (" hd" in t) t = t.replace("full hd", "fhd").replace("ultra hd", "uhd")
            val found = ArrayList<String>(4)
            var start = -1
            for (i in 0..t.length) {
                val inside = i < t.length && t[i].isLetterOrDigit()
                if (inside && start < 0) start = i else if (!inside && start >= 0) { found += t.substring(start, i); start = -1 }
            }
            return found
        }

        /** "FR: TF1", "|FR| TF1", "[FR] TF1", "FR - TF1". A code counts only when a mark follows it. */
        private fun countryPrefix(text: String): Pair<String, String>? = prefix(text)?.let { (code, rest) -> PREFIX_COUNTRIES[code]?.let { it to rest } }

        /** The letters before a mark that separates, and what follows it. */
        private fun prefix(text: String): Pair<String, String>? {
            var i = 0
            while (i < text.length && !text[i].isLetterOrDigit()) i++
            val start = i
            while (i < text.length && text[i].isLetter()) i++
            if (i == start) return null
            val code = text.substring(start, i)
            while (i < text.length && text[i] == ' ') i++
            if (i >= text.length || text[i] !in ":|]-)▎┃") return null
            return code.lowercase(Locale.ROOT) to text.substring(i + 1)
        }

        /** The country a folder is about: the one it names, as in "SK| SOUTH KOREA", then the one its mark stands for. */
        fun countryOfFolder(title: String): String? {
            val text = whole(title)
            val words = words(prefix(text)?.second ?: text).take(4)
            for (length in words.size downTo 1) COUNTRY_NAMES[words.take(length).joinToString("")]?.let { return it }
            return countryPrefix(text)?.first
        }

        /** The country a guide's id ends with: "TF1.fr" is French. Some guides number theirs: "ESPN.us2". */
        fun countryOfGuideId(id: String): String? {
            val dot = id.lastIndexOf('.')
            if (dot < 0) return null
            val code = id.substring(dot + 1).lowercase(Locale.ROOT)
            val letters = code.takeWhile { it.isLetter() }
            if (!code.drop(letters.length).all { it.isDigit() }) return null
            return PREFIX_COUNTRIES[letters] ?: letters.takeIf { it in GUIDE_COUNTRIES }
        }

        /** The country a channel is filed under: by its folder, then its name, then its guide's id. */
        fun countryOf(channel: Channel, folder: String? = channel.group?.let(::countryOfFolder)): String? =
            folder ?: ChannelName(channel.provided).country ?: channel.guideNames.firstNotNullOfOrNull(::countryOfGuideId)

        private val SPACES = Regex("\\s+")
        private val FULL_HD = Regex("full hd", RegexOption.IGNORE_CASE)

        private val QUALITIES = mapOf(
            "lq" to Quality.SD, "sd" to Quality.SD, "480p" to Quality.SD, "576p" to Quality.SD,
            "hd" to Quality.HD, "720p" to Quality.HD, "720" to Quality.HD,
            "fhd" to Quality.FULL_HD, "1080p" to Quality.FULL_HD, "1080i" to Quality.FULL_HD, "1080" to Quality.FULL_HD,
            "uhd" to Quality.ULTRA_HD, "4k" to Quality.ULTRA_HD, "2160p" to Quality.ULTRA_HD, "3840p" to Quality.ULTRA_HD, "8k" to Quality.ULTRA_HD,
        )
        private val ENCODINGS = setOf("hevc", "h264", "h265", "x265", "raw", "hdr", "hdr10", "50fps", "60fps", "50hz", "60hz", "backup", "multi", "vip")
        /** Words two lists spell differently for one station. */
        private val SPELLINGS = mapOf("sports" to "sport")
        /** Stations French guides and lists call by different names. */
        private val ALIASES = mapOf(
            "lequipe" to "lachainelequipe", "lequipetv" to "lachainelequipe", "lequipe21" to "lachainelequipe",
            "histoiretv" to "histoire", "automoto" to "automotolachaine",
        )
        /** What names a theme or an offer where a country goes. */
        private val LABELS = setOf("enf", "kids", "sp", "sport", "sports", "doc", "cine", "prime", "tv", "vip")

        private val PREFIX_COUNTRIES = HashMap<String, String>().apply {
            "fr be ch ca gb us ie au de at es it pt br nl pl tr ro gr se no dk fi bg hr rs hu cz sk al ru ua lt lv lu mt cy ba mx pe uy za ke ng ae il in jp kr hk sg my ph vn nz".split(' ').forEach { put(it, it) }
            putAll(listOf(
                "fra" to "fr", "france" to "fr", "bel" to "be", "qc" to "ca", "uk" to "gb", "usa" to "us", "ger" to "de", "esp" to "es", "ita" to "it", "por" to "pt",
                "uae" to "ae", "ksa" to "sa", "arg" to "ar", "chl" to "cl", "col" to "co", "ecu" to "ec", "cri" to "cr", "pan" to "pa", "dom" to "do", "slv" to "sv", "jam" to "jm", "idn" to "id",
            ))
        }
        /** They end a guide's ids but start a name for another reason: "AR|" is Arabic, "CL|" the Champions League. */
        private val GUIDE_COUNTRIES = setOf("ar", "cl", "co", "ec", "cr", "pa", "do", "sv", "jm", "id", "sa")
        private val SUFFIX_COUNTRIES = mapOf(
            "fr" to "fr", "france" to "fr", "uk" to "gb", "usa" to "us", "us" to "us", "de" to "de", "es" to "es", "it" to "it", "be" to "be", "ch" to "ch", "pt" to "pt", "nl" to "nl",
        )
        /** ISO codes by English name, and by the other names lists use. */
        private val COUNTRY_NAMES: Map<String, String> by lazy {
            HashMap<String, String>().apply {
                putAll(listOf(
                    "china" to "cn", "bosnia" to "ba", "macedonia" to "mk", "kosovo" to "xk", "turkiye" to "tr", "turkey" to "tr", "hongkong" to "hk", "kazachstan" to "kz",
                    "azerbaycan" to "az", "uk" to "gb", "usa" to "us", "espana" to "es", "nederland" to "nl",
                ))
                for (code in Locale.getISOCountries()) put(words(Locale("", code).getDisplayCountry(Locale.ENGLISH)).joinToString(""), code.lowercase(Locale.ROOT))
            }
        }
    }
}
