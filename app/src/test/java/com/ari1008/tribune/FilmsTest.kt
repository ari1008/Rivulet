// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.films.PanelReply
import com.ari1008.tribune.films.PanelTitle
import com.ari1008.tribune.films.WatchRules
import com.ari1008.tribune.films.Watched
import com.ari1008.tribune.live.LiveError
import com.ari1008.tribune.live.LiveSource
import com.ari1008.tribune.locks.AdultFound
import com.ari1008.tribune.locks.AdultShield
import com.ari1008.tribune.locks.FolderCount
import com.ari1008.tribune.locks.LockCode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class FilmsTest {
    private fun titles(json: String, ofSeries: Boolean = false) = ArrayList<PanelTitle>().also { list -> PanelReply.titles(json.byteInputStream(), ofSeries) { list += it } }

    // Lists

    @Test fun `a film in every shape`() {
        val list = titles("""[{"name":"##### FR #####","stream_id":1},
            {"name":"FR - Dune (2021)","stream_id":12,"stream_icon":"http://p.example/a.jpg","rating":"7.8","added":"1700000000","category_id":"3","category_ids":[3,8],"container_extension":"mkv"},
            {"title":"|FR| Heat","stream_id":"13","stream_icon":"","rating":0,"backdrop_path":["","https://p.example/b.jpg"],"is_adult":"1","year":"1995"},{"name":"No id"}]""")
        assertEquals(listOf("12", "13"), list.map { it.id })
        val (dune, heat) = list
        assertEquals("FR - Dune", dune.name); assertEquals("Dune", dune.sortName); assertEquals(2021, dune.year); assertEquals(listOf("3", "8"), dune.folders)
        assertEquals("mkv", dune.container); assertEquals(1_700_000_000L, dune.added); assertFalse(dune.isAdult)
        assertEquals("Heat", heat.sortName); assertEquals(1995, heat.year); assertNull(heat.poster); assertNull(heat.rating); assertEquals("https://p.example/b.jpg", heat.backdrop); assertTrue(heat.isAdult)
    }

    @Test fun `a list cut short is refused`() { assertThrows(LiveError.NotAList::class.java) { titles("""[{"name":"A","stream_id":1},{"name":"B""") } }
    @Test fun `an empty list has many shapes`() { for (reply in listOf("[]", "{}", "false", "null")) assertTrue(titles(reply).isEmpty()) }

    @Test fun `only a short mark in capitals is left out`() {
        assertEquals("Spider-Man - Homecoming", PanelReply.withoutTag("Spider-Man - Homecoming"))
        assertEquals("Heat", PanelReply.withoutTag("4K-FR - Heat")); assertEquals("FR - ", PanelReply.withoutTag("FR - "))
        assertEquals("1984" to null, PanelReply.splitYear("1984")); assertEquals("Film (abcd)" to null, PanelReply.splitYear("Film (abcd)"))
    }

    // Details

    @Test fun `episodes by season, or in lists`() {
        val episode = { id: Int, n: Int -> """{"id":"$id","episode_num":$n,"title":"FR - Dark - S01E0$n - Lies","container_extension":"mkv","info":{"duration":"00:51:10","movie_image":"http://p.example/$id.jpg"}}""" }
        val map = PanelReply.series("""{"info":{"plot":"P","genre":"Drama / Crime","cast":"A, B","releaseDate":"2017-12-01"},"seasons":[{"season_number":1,"name":"One"},{"season_number":9}],"episodes":{"2":[${episode(3, 1)}],"1":[${episode(2, 2)},${episode(1, 1)}]}}""")
        assertEquals(listOf("1", "2", "3"), map.episodes.map { it.id }); assertEquals(listOf(1, 2), map.seasons.map { it.number }); assertEquals("One", map.seasons[0].name)
        assertEquals(3_070_000L, map.episodes[0].file.durationMs); assertEquals("mkv", map.episodes[0].file.container)
        assertEquals(listOf("Drama", "Crime"), map.about.genres); assertEquals(2017, map.about.year)
        assertEquals(2, PanelReply.series("""{"info":[],"episodes":[[${episode(1, 1)},${episode(2, 2)}]]}""").episodes.size)
        assertTrue(PanelReply.series("[]").episodes.isEmpty())
    }

    @Test fun `an episode's own name`() {
        assertEquals("Lies", PanelReply.episodeName("FR - Dark - S01E02 - Lies")); assertNull(PanelReply.episodeName("Dark S01E02")); assertEquals("Lies", PanelReply.episodeName("Lies"))
    }

    @Test fun `a film with no details`() {
        assertEquals(0L, PanelReply.film("""{"info":[],"movie_data":{"container_extension":"mp4"}}""").file.durationMs)
        assertEquals(1080, PanelReply.film("""{"info":{"duration_secs":"7200","video":{"width":1920,"height":800}}}""").file.height)
    }

    // Addresses and ids

    @Test fun `where files are`() {
        val source = LiveSource("http://tv.example:8080/", "me", "a/b")
        assertEquals("http://tv.example:8080/movie/me/a%2Fb/12.mkv", source.film("12", "mkv", false))
        assertEquals("http://tv.example:8080/series/me/a%2Fb/9.mp4", source.film("9", null, true))
    }

    @Test fun `an id comes back as it was`() {
        for (id in listOf(PanelId.Film("12"), PanelId.Series("5"), PanelId.Season("5", 0), PanelId.Episode("5", "a1"))) assertEquals(id, PanelId.of(id.text))
        assertNull(PanelId.of("12"))
    }

    // Where one is

    @Test fun `a resume point is neither the start nor the end`() {
        val hour = 3_600_000L
        assertEquals(0L, WatchRules.after(Watched(), 60_000, hour, 1).positionMs)
        assertEquals(600_000L, WatchRules.after(Watched(), 600_000, hour, 1).positionMs)
        assertTrue(WatchRules.isFinished(3_300_000, hour)); assertFalse(WatchRules.isFinished(3_300_000, 0))
        assertEquals(90_000L, WatchRules.after(Watched(), 90_000, 0, 1).positionMs)
    }

    @Test fun `the episode a series is at`() {
        val seen = mapOf(1 to Watched(isPlayed = true, viewedAt = 5), 2 to Watched(positionMs = 9, viewedAt = 6))
        assertEquals(2, WatchRules.next(listOf(1, 2, 3)) { seen[it] ?: Watched() })
        assertEquals(3, WatchRules.next(listOf(1, 2, 3)) { if (it < 3) Watched(isPlayed = true, viewedAt = it.toLong()) else Watched() })
        assertEquals(1, WatchRules.next(listOf(1, 2, 3)) { Watched() })
        assertEquals(1, WatchRules.next(listOf(1, 2, 3)) { if (it > 1) Watched(isPlayed = true, viewedAt = 1) else Watched() })
        assertNull(WatchRules.next(listOf(1, 2)) { Watched(isPlayed = true, viewedAt = 1) })
    }

    // The lock

    @Test fun `which folders are pornography`() {
        val found = AdultFound.of(mapOf("XXX" to FolderCount(9, 0), "Nuit" to FolderCount(4, 2), "Films" to FolderCount(100, 3), "Empty" to FolderCount(0, 0), "Horreur 18+" to FolderCount(20, 0)))
        assertEquals(setOf("XXX", "Nuit"), found.folders); assertEquals(setOf("Films"), found.mixed)
    }

    @Test fun `what the lock hides`() {
        val shut = AdultShield(folders = setOf("XXX"), cleared = setOf("Art"))
        assertTrue(shut.hides(listOf("Films", "XXX"), false)); assertTrue(shut.hides(listOf("Films"), true)); assertTrue(shut.hides(emptyList(), true))
        assertFalse(shut.hides(listOf("Art"), true)); assertFalse(shut.hides(listOf("Films"), false)); assertFalse(shut.copy(isOpen = true).hides(listOf("XXX"), true))
    }

    @Test fun `a code and its wrong tries`() {
        var kept: String? = null
        val code = LockCode({ kept }, { kept = it })
        assertFalse(code.choose("123")); assertFalse(code.choose("12a4")); assertTrue(code.choose("1234"))
        repeat(4) { assertEquals(LockCode.Attempt.Wrong, code.attempt("0000", 0)) }
        assertEquals(LockCode.Attempt.TooSoon(60_000), code.attempt("0000", 0)); assertEquals(LockCode.Attempt.TooSoon(60_000), code.attempt("1234", 59_999))
        assertEquals(LockCode.Attempt.Opened, code.attempt("1234", 60_000)); assertEquals(LockCode.Attempt.Wrong, code.attempt("0000", 60_001))
    }
}
