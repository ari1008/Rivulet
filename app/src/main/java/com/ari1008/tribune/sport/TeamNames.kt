// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import com.ari1008.tribune.live.plain

/** Phrases of folded words, found in a text as whole words only. */
class PhraseSet(phrases: Collection<String>) {
    private val byFirstWord: Map<String, List<String>> = phrases.toSet().groupBy { it.substringBefore(' ') }
    /** The words a text must have one of to spell a phrase. */
    val firstWords: Set<String> get() = byFirstWord.keys

    /** Whether [text], which comes from [TeamNames.searchable], spells one of the phrases. */
    fun appears(text: String): Boolean {
        var from = 1
        while (from < text.length) {
            val to = text.indexOf(' ', from)
            if (to < 0) return false
            if (to > from) byFirstWord[text.substring(from, to)]?.let { list -> if (list.any { it.length == to - from || " $it " in text }) return true }
            from = to + 1
        }
        return false
    }
}

/** The names a guide can call a team: the source's, those without "FC" and the like, and what French guides write. */
class TeamNames(team: SportTeam) {
    val variants: PhraseSet

    init {
        val names = listOf(team.name, team.shortName).map(::folded)
        val bare = names.map { name -> name.split(' ').filter { it !in CLUB_WORDS }.joinToString(" ") }.filter { it.length > 3 && it !in AMBIGUOUS }
        variants = PhraseSet((names + bare + (names + bare).flatMap { ALIASES[it].orEmpty() }).filter { it.length > 1 })
    }

    /** [text] comes from [searchable]. */
    fun appear(text: String) = variants.appears(text)

    companion object {
        /** Folded and padded, so a search for " lens " finds whole words only. */
        fun searchable(text: String) = " ${folded(text)} "

        /** Small words without accents or punctuation. */
        fun folded(text: String): String {
            // A guide holds a hundred thousand titles, and most have no accent.
            val plain = if (text.all { it < '\u0080' }) text else plain(text)
            val words = StringBuilder(plain.length)
            var between = false
            for (c in plain) {
                if (!c.isLetterOrDigit()) { between = true; continue }
                if (between && words.isNotEmpty()) words.append(' ')
                between = false
                words.append(if (c in 'A'..'Z') c + 32 else c)
            }
            return words.toString()
        }

        private val CLUB_WORDS = setOf(
            "fc", "cf", "ac", "as", "sc", "afc", "cfc", "bc", "cd", "ud", "rc", "rcd", "ca", "ssc", "ogc", "sco", "aj", "vfb", "vfl", "tsg", "fk", "sk", "bk",
            "hb", "hbc", "handball", "basket", "basketball", "ball", "club", "de", "the",
        )
        /** What is left of "Paris FC" also names another club. */
        private val AMBIGUOUS = setOf("paris", "madrid", "milan", "manchester", "london", "real", "stade", "sporting", "united", "city")
        /** Folded source name to what French guides write. */
        private val ALIASES = mapOf(
            "paris saint germain" to listOf("psg", "paris sg", "paris st germain"), "marseille" to listOf("om", "olympique de marseille"),
            "lyon" to listOf("ol", "olympique lyonnais"), "lille" to listOf("losc"), "stade rennais" to listOf("rennes"), "stade de reims" to listOf("reims"),
            "saint etienne" to listOf("st etienne", "asse"), "brest" to listOf("stade brestois"), "auxerre" to listOf("aja"),
            "barcelona" to listOf("barcelone", "barca"), "atletico madrid" to listOf("atletico"), "sevilla" to listOf("seville"), "valencia" to listOf("valence"),
            "real sociedad" to listOf("sociedad"), "athletic club" to listOf("bilbao", "athletic bilbao"), "mallorca" to listOf("majorque"), "girona" to listOf("gerone"),
            "internazionale" to listOf("inter", "inter milan"), "ac milan" to listOf("milan ac", "milan"), "napoli" to listOf("naples"), "as roma" to listOf("rome", "as rome"),
            "juventus" to listOf("juve", "juventus turin"), "atalanta" to listOf("atalanta bergame"), "fiorentina" to listOf("florence"), "bologna" to listOf("bologne"),
            "torino" to listOf("torino fc"), "genoa" to listOf("genes"), "como" to listOf("come"), "venezia" to listOf("venise"),
            "bayern munich" to listOf("bayern"), "borussia dortmund" to listOf("dortmund"), "bayer leverkusen" to listOf("leverkusen"), "cologne" to listOf("fc cologne", "koln"),
            "borussia monchengladbach" to listOf("monchengladbach", "m gladbach"), "mainz" to listOf("mayence"), "sc freiburg" to listOf("fribourg"), "freiburg" to listOf("fribourg"),
            "eintracht frankfurt" to listOf("francfort", "eintracht francfort"), "vfb stuttgart" to listOf("stuttgart"), "rb leipzig" to listOf("leipzig"),
            "manchester united" to listOf("man united", "man utd"), "manchester city" to listOf("man city"), "tottenham hotspur" to listOf("tottenham", "spurs"),
            "wolverhampton wanderers" to listOf("wolverhampton", "wolves"), "west ham united" to listOf("west ham"), "newcastle united" to listOf("newcastle"),
            "nottingham forest" to listOf("nottingham"), "brighton hove albion" to listOf("brighton"), "leeds united" to listOf("leeds"),
            "sporting cp" to listOf("sporting portugal", "sporting lisbonne", "sporting"), "benfica" to listOf("benfica lisbonne"), "porto" to listOf("fc porto"),
            "ajax amsterdam" to listOf("ajax"), "psv eindhoven" to listOf("psv", "eindhoven"), "feyenoord rotterdam" to listOf("feyenoord"),
            "club brugge" to listOf("bruges", "fc bruges"), "anderlecht" to listOf("rsc anderlecht"), "union st gilloise" to listOf("union saint gilloise"),
            "red star belgrade" to listOf("etoile rouge", "etoile rouge de belgrade"), "slavia prague" to listOf("slavia"), "sparta prague" to listOf("sparta"),
            "olympiacos" to listOf("olympiakos", "le piree"), "olympiacos piraeus" to listOf("olympiakos", "le piree"), "f c kobenhavn" to listOf("copenhague"),
            "stade toulousain" to listOf("toulouse"), "racing 92" to listOf("racing", "racing metro"), "stade francais paris" to listOf("stade francais"),
            "bordeaux begles" to listOf("ubb", "bordeaux"), "union bordeaux begles" to listOf("ubb", "bordeaux", "bordeaux begles"),
            "clermont auvergne" to listOf("clermont", "asm"), "stade rochelais" to listOf("la rochelle"), "castres olympique" to listOf("castres"),
            "aviron bayonnais" to listOf("bayonne"), "rc toulonnais" to listOf("toulon"), "montpellier herault" to listOf("montpellier"), "section paloise" to listOf("pau"),
            "ldlc asvel villeurbanne" to listOf("asvel", "villeurbanne"), "asvel lyon villeurbanne" to listOf("asvel", "villeurbanne"), "asvel" to listOf("villeurbanne"),
            "as monaco basket" to listOf("monaco"), "fc barcelona" to listOf("barcelone", "barca"), "fenerbahce" to listOf("fener"),
            "england" to listOf("angleterre"), "scotland" to listOf("ecosse"), "wales" to listOf("pays de galles", "galles"), "ireland" to listOf("irlande"), "italy" to listOf("italie"),
            "spain" to listOf("espagne"), "germany" to listOf("allemagne"), "belgium" to listOf("belgique"), "netherlands" to listOf("pays bas"),
        )
    }
}

/** What tells a match in the title of a programme or the name of a channel: both teams, and no other sport. */
class MatchNames private constructor(val home: TeamNames, private val away: TeamNames, private val own: PhraseSet, private val others: PhraseSet) {
    /** [text] comes from [TeamNames.searchable]. "Handball : PSG - Nantes" is not the football match of the same evening. */
    fun appear(text: String) = home.appear(text) && away.appear(text) && (own.appears(text) || !others.appears(text))

    companion object {
        /** Null for a race, which has no sides. */
        fun of(event: SportEvent): MatchNames? {
            val competition = event.competition ?: return null
            val sport = competition.sport
            // American listings call their own game "football" too: "Bowl Football: Tulane vs. Wyoming".
            val others = Sport.entries.filter { it != sport }.flatMap { it.guideWords }.filter { sport != Sport.AMERICAN_FOOTBALL || it != "football" }
            return MatchNames(TeamNames((event.home ?: return null).team), TeamNames((event.away ?: return null).team), PhraseSet(sport.guideWords + competition.guideWords), PhraseSet(others))
        }
    }
}
