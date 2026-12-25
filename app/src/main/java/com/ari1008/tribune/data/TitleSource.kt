// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import android.util.LruCache
import kotlinx.coroutines.flow.StateFlow

/** Where titles come from: a server, or the films and series of a subscription. The pages and the player know only this. */
interface TitleSource {
    /** Pages already read, shown at once when they are opened again while the source is asked behind. */
    val remembered: LruCache<String, Any>
    /** Moves each time something was watched, marked or read again, so that open pages ask again. */
    val changes: StateFlow<Int>

    suspend fun titles(library: Library, sort: Sort, unwatchedOnly: Boolean, start: Int, limit: Int = 60): TitlePage
    suspend fun search(text: String): List<Title>
    suspend fun favorites(): List<Title>
    suspend fun withPerson(id: String): List<Title>
    suspend fun detail(id: String): TitleDetail
    suspend fun seasons(seriesId: String): List<Title>
    suspend fun episodes(seriesId: String, seasonId: String? = null): List<Title>
    suspend fun nextUp(seriesId: String): Title?
    suspend fun similar(id: String): List<Title>
    suspend fun setPlayed(id: String, played: Boolean)
    suspend fun setFavorite(id: String, favorite: Boolean)

    /** What the services outside know the title by. [version] is the one playing. */
    suspend fun identity(title: Title, version: String? = null): Identity? = Identity.of(title)

    suspend fun after(episode: Title): Title? {
        val all = episodes(episode.seriesId ?: return null)
        return all.getOrNull(all.indexOfFirst { it.id == episode.id }.takeIf { it >= 0 }?.plus(1) ?: return null)
    }
}

/** What Play starts: the title itself, or for a series the episode to go on with. */
suspend fun TitleSource.playable(id: String): Title {
    val title = detail(id).title
    if (title.kind != Kind.SERIES) return title
    val episode = nextUp(id) ?: episodes(id, seasons(id).firstOrNull()?.id).firstOrNull() ?: return title
    return detail(episode.id).title
}
