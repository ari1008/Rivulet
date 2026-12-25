// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.widgets

import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Title
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class WidgetTitlesTest {
    @get:Rule val folder = TemporaryFolder()
    private fun film(id: String, played: Boolean = false) = Title(id, Kind.MOVIE, id, year = 1995, played = played, poster = Picture("http://server/$id.jpg?token=secret"))
    private fun episode(id: String, series: String, at: Long = 0) = Title(id, Kind.EPISODE, id, seriesId = series, seriesName = series, seasonNumber = 1, number = 2, runtimeMs = 100, positionMs = at)

    @Test fun `what was started comes first and a series once`() {
        val picks = WidgetTitles.toWatch(listOf(episode("e2", "Dark", 40), episode("e3", "Dark")), listOf(film("Heat"), film("Seen", played = true))).map(WidgetTitles::of)
        assertEquals(listOf("Dark", "Heat"), picks.map { it.name })
        assertEquals(0.4f, picks[0].progress, 0.001f)
        assertEquals(listOf("S1 E2", "1995"), picks.map { it.detail })
    }
    @Test fun `libraries take turns`() =
        assertEquals(listOf("A1", "B1", "A2", "A3"), WidgetTitles.arrivals(listOf(listOf(film("A1"), film("A2"), film("A3")), listOf(film("B1")))).map { it.id })
    @Test fun `the server's address stays out and only the posters in use are kept`() {
        val store = WidgetStore(folder.root)
        assertEquals(WidgetTitles(), store.read())
        val titles = WidgetTitles(toWatch = listOf(WidgetTitles.of(film("Heat"))))
        store.write(titles)
        assertEquals(titles, store.read())
        assertFalse(folder.root.resolve("titles.json").readText().contains("server"))
        val kept = titles.toWatch[0].poster!!
        val old = WidgetTitles.fileName(Picture("old"))
        for (name in listOf(kept, old)) store.picture(name)!!.writeText("x")
        store.keepOnly(setOf(kept))
        assertTrue(store.picture(kept)!!.exists())
        assertFalse(store.picture(old)!!.exists())
        assertEquals(titles, store.read())
    }
    @Test fun `no other file can be asked for`() { for (name in listOf("titles.json", "../account", "", "a.webp")) assertNull(WidgetStore(folder.root).picture(name)) }
}
