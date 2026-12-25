// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.subtitles

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.security.MessageDigest
import java.util.UUID

@Serializable data class AddedSubtitle(val id: String, val name: String, val language: String?, val onlineId: String? = null)

/** What the person added to one title, the one last used, and the delay they set for each subtitle. */
@Serializable data class TitleSubtitles(val files: List<AddedSubtitle> = emptyList(), val selected: String? = null, val delays: Map<String, Long> = emptyMap())

/** The subtitles found online or picked by hand, kept for each title, streamed or downloaded. */
class AddedSubtitles(private val folder: File) {
    private val known = HashMap<String, TitleSubtitles>()

    @Synchronized fun of(key: String): TitleSubtitles = known.getOrPut(key) {
        val kept = runCatching { Json.decodeFromString<TitleSubtitles>(index(key).readText()) }.getOrNull() ?: TitleSubtitles()
        val files = kept.files.filter { file(key, it).exists() }
        kept.copy(files = files, selected = kept.selected.takeIf { s -> files.any { it.id == s } })
    }

    fun file(key: String, added: AddedSubtitle) = File(place(key), "${added.id}.txt")

    /** The same online subtitle twice is kept once. */
    @Synchronized fun add(key: String, file: SubtitleFile, name: String, language: String?, onlineId: String? = null): AddedSubtitle {
        val title = of(key)
        val added = title.files.firstOrNull { onlineId != null && it.onlineId == onlineId } ?: AddedSubtitle(UUID.randomUUID().toString(), name, language, onlineId).also {
            place(key).mkdirs()
            file(key, it).writeText(file.text)
        }
        save(key, title.copy(files = title.files.filter { it.id != added.id } + added, selected = added.id))
        return added
    }

    /** Null when another subtitle, or none, is on. */
    fun select(key: String, id: String?) = change(key) { it.copy(selected = id) }
    /** [track] is an added file, or a subtitle of the title itself. */
    fun delay(key: String, track: String, ms: Long) = change(key) { it.copy(delays = if (ms == 0L) it.delays - track else it.delays + (track to ms)) }

    @Synchronized fun remove(key: String, id: String) {
        of(key).files.firstOrNull { it.id == id }?.let { file(key, it).delete() }
        change(key) { t -> t.copy(files = t.files.filter { it.id != id }, selected = t.selected.takeIf { it != id }, delays = t.delays - id) }
    }

    @Synchronized private fun change(key: String, how: (TitleSubtitles) -> TitleSubtitles) {
        val before = of(key)
        val after = how(before)
        if (after != before) save(key, after)
    }

    private fun save(key: String, title: TitleSubtitles) {
        known[key] = title
        if (title == TitleSubtitles()) { place(key).deleteRecursively(); return }
        runCatching {
            place(key).mkdirs()
            val fresh = File(place(key), "index.new")
            fresh.writeText(Json.encodeToString(title))
            fresh.renameTo(index(key))
        }
    }

    private fun index(key: String) = File(place(key), "index.json")
    /** A key holds the server's name, so the folder is named by its hash. */
    private fun place(key: String) = File(folder, MessageDigest.getInstance("SHA-256").digest(key.toByteArray()).take(12).joinToString("") { "%02x".format(it) })
}
