// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.widgets

import com.ari1008.tribune.catalog.writeWhole
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.services.ServiceJson
import java.io.File
import java.security.MessageDigest
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

/** A title as a widget shows it: enough to draw it with the app closed and the server off. */
@Serializable
data class WidgetTitle(val id: String, val name: String, val detail: String? = null, val progress: Float = 0f, /** A file beside this one. */ val poster: String? = null)
@Serializable
data class WidgetTitles(val toWatch: List<WidgetTitle> = emptyList(), val arrivals: List<WidgetTitle> = emptyList()) {
    companion object {
        const val LIMIT = 8

        /** What was started, one line for each series, then the list of the person. */
        fun toWatch(resume: List<Title>, favorites: List<Title>): List<Title> =
            (resume + favorites.filter { !it.played }).distinctBy { it.seriesId ?: it.id }.take(LIMIT)

        /** The newest of each library in turn, so that a large one does not take all the places. */
        fun arrivals(libraries: List<List<Title>>): List<Title> =
            (0 until LIMIT).flatMap { at -> libraries.mapNotNull { it.getOrNull(at) } }.distinctBy { it.id }.take(LIMIT)

        fun of(title: Title) = WidgetTitle(
            title.id, title.headline,
            if (title.kind == Kind.EPISODE) title.seasonNumber?.let { s -> title.number?.let { "S$s E$it" } } else title.year?.toString(),
            title.progress, title.poster?.let(::fileName),
        )
        /** Says nothing of the server or the title. */
        fun fileName(picture: Picture) = MessageDigest.getInstance("SHA-256").digest(picture.address.toByteArray()).take(12).joinToString("") { "%02x".format(it) } + ".webp"
    }
}

/** What the widgets and the TV's own home page show, on the device. */
class WidgetStore(private val folder: File) {
    private val list get() = File(folder, "titles.json")
    fun read(): WidgetTitles = runCatching { ServiceJson.decodeFromString<WidgetTitles>(list.readText()) }.getOrDefault(WidgetTitles())
    fun write(titles: WidgetTitles) = writeWhole(list) { it.write(ServiceJson.encodeToString(titles).toByteArray()) }

    /** Null for a name that is not one of [WidgetTitles.fileName]. */
    fun picture(name: String): File? = File(folder, name).takeIf { NAME.matches(name) }
    fun keepOnly(names: Set<String>) { folder.listFiles()?.forEach { if (NAME.matches(it.name) && it.name !in names) it.delete() } }

    private companion object { val NAME = Regex("[0-9a-f]{24}\\.webp") }
}
