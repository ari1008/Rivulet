// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import java.text.Normalizer

/** How well a name answers a search: the whole name, then its start, then the start of a word, then anywhere in it. */
enum class SearchRank {
    NONE, CONTAINS, WORD_START, START, EXACT;

    companion object {
        fun of(name: String, query: String): SearchRank {
            val n = normalized(name)
            val q = normalized(query)
            if (q.isEmpty() || n.isEmpty()) return NONE
            val bare = listOf("the ", "a ", "an ").firstOrNull { n.startsWith(it) }?.let { n.removePrefix(it) } ?: n
            return when {
                n == q || bare == q -> EXACT
                n.startsWith(q) || bare.startsWith(q) -> START
                " $q" in " $n" -> WORD_START
                q in n -> CONTAINS
                else -> NONE
            }
        }

        private val MARKS = Regex("\\p{Mn}+")

        /** Lowercase, without accents nor punctuation ("Ocean's" is "oceans"), and "œ" typed as two letters. */
        fun normalized(text: String): String {
            var plain = text.lowercase()
            if (plain.any { it.code > 127 }) plain = Normalizer.normalize(plain.replace("œ", "oe").replace("æ", "ae"), Normalizer.Form.NFD).replace(MARKS, "")
            val out = StringBuilder(plain.length)
            var space = false
            for (c in plain) {
                if (c.isLetterOrDigit()) {
                    if (space && out.isNotEmpty()) out.append(' ')
                    space = false
                    out.append(c)
                } else if (c.isWhitespace() || c in "-_.,:") space = true
            }
            return out.toString()
        }
    }
}

/**
 * Finds texts by their words, mistakes of typing included, without asking a server. The last word of a search may be
 * unfinished. Documents are the places in the list given.
 */
class FuzzyIndex(documents: Sequence<List<Text>>) {
    /** Text of a document. A match in a lower [field] ranks higher. */
    class Text(val value: String, val field: Int)
    data class Match(val document: Int, /** Over all the words. */ val typos: Int, /** The least important field a word was found in. */ val field: Int)

    /** Unique words in order, so that those with the same first letter follow each other. */
    private val words: Array<String>
    /** For each word its documents, the field in the low bits. */
    private val places: Array<IntArray>

    init {
        val byWord = HashMap<String, IntList>()
        // Actors come back title after title, and taking a name apart is the slow part.
        val known = HashMap<String, Set<String>>()
        documents.forEachIndexed { document, texts ->
            val best = HashMap<String, Int>()
            for (text in texts) for (word in known.getOrPut(text.value) { indexedWords(text.value) }) best.merge(word, text.field, ::minOf)
            for ((word, field) in best) byWord.getOrPut(word) { IntList() }.add(document * FIELDS + field)
        }
        words = byWord.keys.toTypedArray().also { it.sort() }
        places = Array(words.size) { byWord.getValue(words[it]).toArray() }
    }

    /** Documents holding every word of [query], in no order. Fields past [maxField] are not looked at. */
    fun matches(query: String, maxField: Int = FIELDS): List<Match> {
        val terms = SearchRank.normalized(query).split(' ').filter { it.isNotEmpty() }
        var found: Map<Int, Match>? = null
        terms.forEachIndexed { i, term ->
            val hits = documents(term, i == terms.lastIndex, maxField)
            found = found?.let { before ->
                buildMap { for ((document, old) in before) hits[document]?.let { put(document, Match(document, old.typos + it.typos, maxOf(old.field, it.field))) } }
            } ?: hits
        }
        return found?.values?.toList().orEmpty()
    }

    private fun documents(term: String, isStart: Boolean, maxField: Int): Map<Int, Match> {
        val allowed = allowedTypos(term.length)
        val found = HashMap<Int, Match>()
        for (i in candidates(term, allowed)) {
            val typos = typos(term, words[i], isStart, allowed) ?: continue
            for (place in places[i]) {
                val document = place / FIELDS
                val field = place % FIELDS
                if (field > maxField) continue
                val best = found[document]
                if (best == null || typos < best.typos || typos == best.typos && field < best.field) found[document] = Match(document, typos, field)
            }
        }
        return found
    }

    /** With fewer than two typos allowed the first letter has to be right, so only its words are read. */
    private fun candidates(term: String, allowed: Int): IntRange {
        if (allowed >= 2) return words.indices
        val first = term[0]
        return firstIndex { it[0] >= first } until firstIndex { it[0] > first }
    }

    private inline fun firstIndex(isAtOrPast: (String) -> Boolean): Int {
        var low = 0
        var high = words.size
        while (low < high) { val middle = (low + high) / 2; if (isAtOrPast(words[middle])) high = middle else low = middle + 1 }
        return low
    }

    private class IntList {
        private var values = IntArray(2)
        private var size = 0
        fun add(value: Int) { if (size == values.size) values = values.copyOf(size * 2); values[size++] = value }
        fun toArray(): IntArray = values.copyOf(size)
    }

    companion object {
        private const val FIELDS = 4

        /**
         * The words of [text], those after an apostrophe on their own too ("L'Odyssée" is found by "odyssee"), and each
         * two neighbours joined ("Spider-Man" is found by "spiderman").
         */
        fun indexedWords(text: String): Set<String> {
            val whole = SearchRank.normalized(text).split(' ').filter { it.isNotEmpty() }
            val words = HashSet(whole)
            whole.zipWithNext { a, b -> words += a + b }
            if (text.any { it == '\'' || it == '’' }) words += SearchRank.normalized(text.replace('\'', ' ').replace('’', ' ')).split(' ').filter { it.isNotEmpty() }
            return words
        }

        fun allowedTypos(length: Int) = when { length < 5 -> 0; length < 9 -> 1; else -> 2 }

        /**
         * How many typos turn [term] into [word], or into a start of it; null past [limit]. A typo is a letter added,
         * missing, changed, or swapped with its neighbour. A wrong first letter counts double.
         */
        fun typos(term: String, word: String, isStart: Boolean, limit: Int): Int? {
            if (term.isEmpty() || word.isEmpty() || word.length < term.length - limit) return null
            if (!isStart && word.length > term.length + limit) return null
            if (word.startsWith(term) && (isStart || word.length == term.length)) return 0
            if (limit <= 0) return null
            val firstLetter = if (term[0] == word[0]) 0 else 1
            if (firstLetter >= limit) return null
            // Letters past this can only add typos.
            val width = minOf(word.length, term.length + limit)
            var beforePrevious = IntArray(width + 1)
            var previous = IntArray(width + 1) { it }
            var current = IntArray(width + 1)
            for (i in 1..term.length) {
                current[0] = i
                var rowBest = i
                for (j in 1..width) {
                    var cost = minOf(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + if (term[i - 1] == word[j - 1]) 0 else 1)
                    if (i > 1 && j > 1 && term[i - 1] == word[j - 2] && term[i - 2] == word[j - 1]) cost = minOf(cost, beforePrevious[j - 2] + 1)
                    current[j] = cost
                    rowBest = minOf(rowBest, cost)
                }
                if (rowBest > limit) return null
                val spare = beforePrevious; beforePrevious = previous; previous = current; current = spare
            }
            val distance = (if (isStart) previous.min() else previous[width]) + firstLetter
            return distance.takeIf { it <= limit }
        }
    }
}
