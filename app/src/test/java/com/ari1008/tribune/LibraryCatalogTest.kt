// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Title
import org.junit.Assert.*
import org.junit.Test

import java.io.File
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Before

class LibraryCatalogTest {
    private lateinit var folder: File
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var clock = 1_000_000_000L
    @Before fun open() { folder = File.createTempFile("catalog", "").apply { delete(); mkdirs() } }
    @After fun close() { scope.cancel(); folder.deleteRecursively() }

    private class Server(var count: Int, override val owner: String = "s|u") : CatalogSource {
        var refusals = 0
        /** Nothing past this is given. */
        var stopsAt = Int.MAX_VALUE
        val asked = ArrayList<Pair<Int, Int>>()
        override suspend fun libraries() = listOf(Library("1", "Films", Kind.MOVIE))
        override suspend fun entries(library: Library, start: Int, limit: Int): CatalogPage {
            synchronized(asked) { asked += start to limit }
            if (start >= stopsAt || refusals-- > 0) throw IOException()
            val items = (start until minOf(start + limit, count)).map { entry("Film $it", 2000, id = "$it", credits = listOf(credit("Anna", photo = true)), studios = listOf("Netflix")) }
            return CatalogPage(items, count, items.size)
        }
    }
    private fun catalog() = LibraryCatalog(CatalogFiles(folder) { clock }, null, { FilmAwards() }, scope, { clock }, retryDelay = 1, saveEvery = 0)

    @Test fun `reads page after page, and answers`() = runBlocking {
        val server = Server(650)
        val catalog = catalog()
        catalog.follow(server); catalog.waitForReading()
        assertEquals(listOf(0 to 300, 300 to 300, 600 to 300), server.asked)
        assertEquals(650, catalog.entries.size)
        assertEquals("Film 649", catalog.search("film 649").titles.first().name)
        assertEquals(650, catalog.collections()!!.platforms.single().count)
        assertFalse(catalog.state.value.isReading)
        assertFalse(catalog.state.value.isUnfinished)
    }
    @Test fun `kept for the next time, and only counted then`() = runBlocking {
        catalog().apply { follow(Server(40)); waitForReading() }
        val server = Server(40)
        val again = catalog().apply { follow(server); waitForReading() }
        assertEquals(listOf(0 to 1), server.asked)
        assertEquals("Anna", again.entries[7].credits.single().person.name)
        assertNotNull(again.entries[7].credits.single().person.picture)
    }
    @Test fun `each server is kept apart, and one that is off keeps its titles`() = runBlocking {
        class Both(override val parts: List<Server>) : CatalogSource by parts[0] { override val owner = parts.joinToString("+") { it.owner } }
        val first = Server(40); val second = Server(30, "t|u")
        catalog().apply { follow(first); waitForReading() }
        first.asked.clear()
        val catalog = catalog().apply { follow(Both(listOf(first, second))); waitForReading() }
        assertEquals(70, catalog.entries.size)
        // What was read of the first before there was a second still serves.
        assertEquals(listOf(0 to 1), first.asked)
        clock += 16 * 60_000; second.refusals = 100
        catalog.refresh(); catalog.waitForReading()
        assertEquals(70, catalog.entries.size)
        assertTrue(catalog.state.value.isUnfinished)
    }
    @Test fun `read again when the count or the hour says so`() = runBlocking {
        val server = Server(40)
        val catalog = catalog().apply { follow(server); waitForReading() }
        server.count = 41
        catalog.refresh(); catalog.waitForReading()
        assertEquals(40, catalog.entries.size)
        clock += 16 * 60_000
        catalog.refresh(); catalog.waitForReading()
        assertEquals(41, catalog.entries.size)
        server.asked.clear(); clock += 7 * 3_600_000
        catalog.refresh(); catalog.waitForReading()
        assertEquals(listOf(0 to 300), server.asked)
    }
    @Test fun `a slow server is asked for less`() = runBlocking {
        val server = Server(100).apply { refusals = 1 }
        catalog().apply { follow(server); waitForReading() }
        assertEquals(listOf(0 to 300, 0 to 100), server.asked)
    }
    @Test fun `a first reading goes on from where it stopped`() = runBlocking {
        val server = Server(650).apply { stopsAt = 300 }
        catalog().apply { follow(server); waitForReading(); assertTrue(state.value.isUnfinished); assertEquals(300, entries.size) }
        server.stopsAt = Int.MAX_VALUE; server.asked.clear()
        val again = catalog().apply { follow(server); waitForReading() }
        assertEquals(300 to 300, server.asked.first())
        assertEquals(650, again.entries.size)
        assertEquals(650, again.entries.mapTo(HashSet()) { it.title.id }.size)
    }
    @Test fun `another account starts from nothing`() = runBlocking {
        val catalog = catalog().apply { follow(Server(40)); waitForReading() }
        catalog.follow(Server(3, "s|other")); catalog.waitForReading()
        assertEquals(3, catalog.entries.size)
        catalog.follow(null)
        assertTrue(catalog.entries.isEmpty())
    }
    @Test fun `marks are taken from the title read last`() = runBlocking {
        val catalog = catalog().apply { follow(Server(5)); waitForReading() }
        val before = catalog.state.value.titles
        catalog.replace(catalog.entries[2].title.copy(played = true))
        assertTrue(catalog.entries[2].title.played)
        assertTrue(catalog.state.value.titles > before)
    }
    @Test fun `where titles stream is asked once a week`() = runBlocking {
        // Several are asked at once.
        val asked = java.util.concurrent.atomic.AtomicInteger()
        val guide = StreamingGuide(folder.resolve("guide.json"), scope, { clock }) { PlatformSource { _, id -> asked.incrementAndGet(); if (id == 2) throw IOException() else setOf(StreamingPlatform.HULU) } }
        val entries = listOf(entry("A", ids = Ids(tmdb = 1)), entry("B", ids = Ids(tmdb = 2)), entry("C"), entry("D", ids = Ids(tmdb = 1)))
        var changes = 0
        guide.update(entries) { changes++ }; guide.waitForUpdate()
        assertEquals(2, asked.get()); assertEquals(1, changes)
        assertEquals(mapOf("movie/1" to setOf(StreamingPlatform.HULU)), guide.platforms())
        guide.update(entries) { changes++ }; guide.waitForUpdate()
        assertEquals(3, asked.get())
        clock += 8 * 24 * 3_600_000L
        guide.update(entries) { changes++ }; guide.waitForUpdate()
        assertEquals(5, asked.get())
    }
}
