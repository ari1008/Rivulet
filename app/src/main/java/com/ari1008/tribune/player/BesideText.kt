// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.text.Cue
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.text.CuesWithTiming
import androidx.media3.extractor.text.DefaultSubtitleParserFactory
import androidx.media3.extractor.text.SubtitleParser
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/** A subtitle kept on this device: saved with a download, found online or picked by the person. */
data class BesideFile(val id: String, val file: File, val name: String?, val language: String?,
    /** Added by the person, who can take it away. */
    val isAdded: Boolean = false)

/** What is on screen between two moments. */
class TimedCues(val startMs: Long, val endMs: Long, val cues: List<Cue>)

/**
 * Draws the subtitles of this device over any title. They are read here and not by the player, so that adding one never
 * opens the film again: a subscription may allow a single stream.
 */
@OptIn(UnstableApi::class)
class BesideText(private val scope: CoroutineScope, private val position: () -> Long) {
    var files by mutableStateOf<List<BesideFile>>(emptyList()); private set
    var chosen by mutableStateOf<String?>(null); private set
    var cues by mutableStateOf<List<Cue>>(emptyList()); private set
    /** Above zero shows them later. */
    var delayMs by mutableLongStateOf(0L)
    var failed by mutableStateOf(false); private set
    private var job: Job? = null

    fun clear() { choose(null); files = emptyList(); delayMs = 0; failed = false }
    fun also(more: List<BesideFile>) { files = (files.filter { f -> more.none { it.id == f.id } } + more) }
    fun remove(id: String) { if (chosen == id) choose(null); files = files.filter { it.id != id } }

    fun choose(id: String?) {
        job?.cancel()
        chosen = id; cues = emptyList(); failed = false
        val file = files.firstOrNull { it.id == id } ?: return
        job = scope.launch {
            val all = withContext(Dispatchers.IO) { runCatching { read(file.file) }.getOrDefault(emptyList()) }
            if (all.isEmpty()) { failed = true; chosen = null; return@launch }
            while (true) {
                val at = position() - delayMs
                val now = at(all, at)
                if (now != cues) cues = now
                delay(60)
            }
        }
    }

    companion object {
        /** SRT, WebVTT and ASS, told apart by what they hold. */
        fun mime(text: String): String? {
            val start = text.trimStart('\uFEFF', ' ', '\n', '\r', '\t')
            return when {
                start.startsWith("WEBVTT") -> MimeTypes.TEXT_VTT
                start.contains("[Script Info]", true) || start.contains("[Events]", true) -> MimeTypes.TEXT_SSA
                text.contains("-->") -> MimeTypes.APPLICATION_SUBRIP
                else -> null
            }
        }

        fun read(file: File): List<TimedCues> {
            val text = file.readText()
            val mime = mime(text) ?: return emptyList()
            val parser = DefaultSubtitleParserFactory().create(Format.Builder().setSampleMimeType(mime).build())
            val found = ArrayList<TimedCues>()
            val bytes = text.toByteArray()
            parser.parse(bytes, 0, bytes.size, SubtitleParser.OutputOptions.allCues()) { timed: CuesWithTiming ->
                if (timed.cues.isEmpty() || timed.startTimeUs == C.TIME_UNSET) return@parse
                val end = if (timed.durationUs == C.TIME_UNSET) timed.startTimeUs + 5_000_000 else timed.startTimeUs + timed.durationUs
                found += TimedCues(timed.startTimeUs / 1000, end / 1000, timed.cues)
            }
            return found.sortedBy { it.startMs }
        }

        /** Two lines spoken at once are both shown. */
        fun at(all: List<TimedCues>, ms: Long): List<Cue> {
            var last = all.binarySearch { it.startMs.compareTo(ms) }.let { if (it >= 0) it else -it - 2 }
            while (last + 1 < all.size && all[last + 1].startMs <= ms) last++
            if (last < 0) return emptyList()
            // A line rarely stays under more than a few later ones.
            return (maxOf(0, last - 12)..last).map(all::get).filter { ms < it.endMs }.flatMap { it.cues }
        }
    }
}
