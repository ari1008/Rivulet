// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.SAXException
import org.xml.sax.helpers.DefaultHandler
import java.io.BufferedInputStream
import java.io.InputStream
import java.util.zip.GZIPInputStream
import javax.xml.parsers.SAXParserFactory

/**
 * Reads an XMLTV guide as it downloads, packed or not. A guide can hold a million programmes, so each one is handed
 * over at once and nothing is kept here.
 *
 * [wanted] is asked once, when the guide's channels are known, and answers which of them matter.
 */
class GuideReader(
    private val from: Long, private val until: Long,
    private val wanted: (channels: Map<String, List<String>>) -> Set<String>,
    private val found: (channel: String, Programme) -> Unit,
) {
    var count = 0; private set

    fun read(input: InputStream) {
        val buffered = BufferedInputStream(input, 1 shl 16)
        buffered.mark(2)
        val packed = buffered.read() == 0x1f && buffered.read() == 0x8b
        buffered.reset()
        val handler = Handler()
        try {
            SAXParserFactory.newInstance().newSAXParser().parse(InputSource(if (packed) GZIPInputStream(buffered, 1 shl 16) else buffered), handler)
        } catch (e: SAXException) {
            // Panels cut long guides short: what was read before the cut is good.
            if (count == 0) throw LiveError.NotAList()
        }
        handler.finish()
    }

    /** A programme with no end lasts until the channel's next one. */
    private class Open(val start: Long, val make: (Long) -> Programme)

    private inner class Handler : DefaultHandler() {
        private val channels = HashMap<String, MutableList<String>>()
        private var keep: Set<String>? = null
        private val open = HashMap<String, Open>()
        private val text = StringBuilder()
        private var channel: String? = null
        private var programme: String? = null
        private var start = 0L
        private var stop = 0L
        private var title: String? = null
        private var subtitle: String? = null
        private var about: String? = null
        private var category: String? = null
        private var picture: String? = null
        private var listening = false

        // A guide is only text: nothing it names is ever opened.
        override fun resolveEntity(publicId: String?, systemId: String?) = InputSource(java.io.StringReader(""))

        private fun name(local: String?, qualified: String?) = if (local.isNullOrEmpty()) qualified.orEmpty() else local

        override fun startElement(uri: String?, localName: String?, qName: String?, attributes: Attributes) {
            text.setLength(0)
            listening = false
            when (name(localName, qName)) {
                "channel" -> channel = attributes.getValue("id")?.also { channels.getOrPut(it) { ArrayList(1) } }
                "display-name" -> listening = channel != null
                "programme" -> {
                    val kept = keep ?: wanted(channels).also { keep = it }
                    val id = attributes.getValue("channel")
                    programme = null; title = null; subtitle = null; about = null; category = null; picture = null
                    if (id == null || id !in kept) return
                    start = time(attributes.getValue("start")) ?: return
                    stop = time(attributes.getValue("stop")) ?: 0
                    if (start >= until || (stop in 1..from)) return
                    programme = id
                }
                "icon" -> if (programme != null && picture == null) picture = attributes.getValue("src")?.ifBlank { null }
                "title", "sub-title", "desc", "category" -> listening = programme != null
            }
        }

        override fun characters(ch: CharArray, offset: Int, length: Int) { if (listening) text.append(ch, offset, length) }

        private fun words() = text.toString().replace(SPACES, " ").trim().ifEmpty { null }

        override fun endElement(uri: String?, localName: String?, qName: String?) {
            when (name(localName, qName)) {
                "display-name" -> channel?.let { id -> words()?.let { channels[id]?.add(it) } }
                "channel" -> channel = null
                "title" -> if (title == null) title = words()
                "sub-title" -> if (subtitle == null) subtitle = words()
                "desc" -> if (about == null) about = words()
                "category" -> if (category == null) category = words()
                "programme" -> end()
            }
            listening = false
        }

        private fun end() {
            val id = programme ?: return
            programme = null
            val title = title ?: return
            val begins = start
            open.remove(id)?.let { if (begins > it.start) give(id, it.make(begins)) }
            val (subtitle, about, category, picture) = listOf(subtitle, about, category, picture)
            if (stop > begins) give(id, Programme(begins, stop, title, subtitle, about, category, picture))
            else open[id] = Open(begins) { Programme(begins, it, title, subtitle, about, category, picture) }
        }

        private fun give(id: String, programme: Programme) {
            if (programme.stop <= from) return
            count++
            found(id, programme)
        }

        fun finish() { open.forEach { (id, last) -> give(id, last.make(last.start + 2 * 3_600_000)) } }
    }

    companion object {
        private val SPACES = Regex("\\s+")

        /** "20261225203000 +0100". Without a zone it is universal time. Worked out by hand: a guide has a million of them. */
        fun time(text: String?): Long? {
            val t = text?.trim() ?: return null
            fun digits(at: Int, n: Int): Int? {
                if (at + n > t.length) return null
                var value = 0
                for (i in at until at + n) { val d = t[i] - '0'; if (d !in 0..9) return null; value = value * 10 + d }
                return value
            }
            val year = digits(0, 4) ?: return null
            val month = digits(4, 2)?.takeIf { it in 1..12 } ?: return null
            val day = digits(6, 2)?.takeIf { it in 1..31 } ?: return null
            val hour = digits(8, 2) ?: 0
            val minute = digits(10, 2) ?: 0
            val second = digits(12, 2) ?: 0
            // Days since 1970, counting years from March so that leap days fall at the end.
            val y = if (month <= 2) year - 1 else year
            val m = (month + 9) % 12
            val days = 365L * y + y / 4 - y / 100 + y / 400 + (m * 306 + 5) / 10 + day - 1 - 719468
            var ms = (((days * 24 + hour) * 60 + minute) * 60 + second) * 1000
            val sign = t.indexOfFirst { it == '+' || it == '-' }
            if (sign > 0) {
                val zone = t.substring(sign + 1).filter { it.isDigit() }
                if (zone.length >= 4) ms -= (if (t[sign] == '+') 1 else -1) * (zone.take(2).toLong() * 60 + zone.substring(2, 4).toLong()) * 60_000
            }
            return ms
        }
    }
}
