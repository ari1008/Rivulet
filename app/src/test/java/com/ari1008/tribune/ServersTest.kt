// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.AllServers
import com.ari1008.tribune.data.Home
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.PlaybackEvent
import com.ari1008.tribune.data.PlaybackReport
import com.ari1008.tribune.data.PlexRoute
import com.ari1008.tribune.data.Row
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.ServerTag
import com.ari1008.tribune.data.SignedIn
import com.ari1008.tribune.data.TaggedServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleCopies
import com.ari1008.tribune.data.TitleDetail
import com.ari1008.tribune.data.owner
import java.lang.reflect.Proxy
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

private fun account(server: String, user: String = "u", kind: ServerKind = ServerKind.EMBY, name: String = server, token: String = "t") = Account("http://$server.test", server, name, user, user, token, kind)
private fun film(id: String, name: String, year: Int? = 2000, at: Long = 0) = Title(id, Kind.MOVIE, name, year = year, positionMs = at)

/** Answers what the tests ask, and nothing else. */
private class Fake(override val account: Account, val films: List<Title> = emptyList(), val ids: Map<String, Ids> = emptyMap()) :
    MediaServer by (Proxy.newProxyInstance(MediaServer::class.java.classLoader, arrayOf(MediaServer::class.java)) { _, method, _ -> if (method.name == "getDownloads") null else throw UnsupportedOperationException(method.name) } as MediaServer) {
    override val owner get() = account.owner
    override val parts get() = listOf<MediaServer>(this)
    override fun of(id: String): MediaServer = this
    override val changes = MutableStateFlow(0)
    override val downloads = Proxy.newProxyInstance(MediaServer::class.java.classLoader, arrayOf(com.ari1008.tribune.data.ServerDownloads::class.java)) { _, _, _ -> null } as com.ari1008.tribune.data.ServerDownloads
    override fun changed() { changes.value++ }
    /** Closed while it is off. */
    var gate: CompletableDeferred<Unit>? = null
    var error: Exception? = null
    val asked = java.util.Collections.synchronizedList(ArrayList<String>())
    private suspend fun <T> say(what: T): T { gate?.await(); error?.let { throw it }; return what }
    override suspend fun libraries() = say(listOf(Library("1", "Films", Kind.MOVIE)))
    override suspend fun home() = say(Home(films.firstOrNull(), films, listOf(Row(Library("1", "Films", Kind.MOVIE), films)), listOf(Library("1", "Films", Kind.MOVIE))))
    override suspend fun search(text: String) = say(films.filter { text.lowercase() in it.name.lowercase() })
    override suspend fun detail(id: String): TitleDetail { asked += id; return say(TitleDetail(films.first { it.id == id }, emptyList(), emptyList())) }
    override suspend fun identity(title: Title, version: String?): Identity? { asked += title.id; return Identity(title.name, title.year, ids[title.id] ?: Ids.NONE) }
    override suspend fun report(event: PlaybackEvent, report: PlaybackReport) { asked += report.itemId }
}

class ServersTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    @After fun close() = scope.cancel()
    private fun tagged(fake: Fake) = TaggedServer(fake, ServerTag.of(fake.owner))
    private fun all(vararg servers: MediaServer) = AllServers(servers.toList(), scope, patience = 300, shortPatience = 50)

    private val home = Fake(account("home"), listOf(film("1", "Alien", 1979), film("2", "Dune", 2021, at = 5)))
    private val away = Fake(account("away", kind = ServerKind.PLEX), listOf(film("1", "Heat", 1995), film("2", "Dune", 2020, at = 9)))

    // Who is signed in

    @Test fun `the first server keeps its ids for good, the others get a tag that never changes`() {
        val a = account("a"); val b = account("b")
        val both = SignedIn().with(a).with(b)
        assertNull(both.tag(a.owner))
        val tag = both.tag(b.owner)!!.name
        val alone = both.without(a.owner)
        assertEquals(tag, alone.tag(b.owner)!!.name)
        assertNull(alone.with(a).tag(a.owner))
        assertEquals(listOf(b, a), alone.with(a).accounts)
    }
    @Test fun `signing in again takes the place of the old sign-in, and one that left does not come back`() {
        val both = SignedIn().with(account("a")).with(account("b"))
        assertEquals(listOf("new", "t"), both.with(account("a", token = "new")).accounts.map { it.token })
        assertEquals(3, both.with(account("a", user = "other")).accounts.size)
        assertEquals(1, both.without("a|u").updated(account("a", token = "new")).accounts.size)
    }

    // Ids

    @Test fun `ids leave with a tag and come back without`() = runBlocking {
        val server = all(home, tagged(away))
        val found = server.search("heat").single()
        assertTrue(found.id != "1")
        assertEquals("Heat", server.detail(found.id).title.name)
        assertEquals("Alien", server.detail("1").title.name)
        server.report(PlaybackEvent.STARTED, PlaybackReport(found.id, null, "s", 0, isPaused = false, playMethod = "DirectPlay"))
        assertEquals(listOf("1", "1"), away.asked)
        assertEquals(away.owner, server.of(found.id).owner)
        assertSame(home, server.of("1"))
    }
    @Test fun `each Plex server has its own stand-in address`() {
        val tag = ServerTag.of("x|u")
        assertEquals("http://${tag.name}.plex.invalid/art/1", tag.on(Picture(PlexRoute.address("art/1"), true)).address)
        assertEquals("http://emby.test/1", tag.on(Picture("http://emby.test/1")).address)
    }

    // Together

    @Test fun `the home page takes from each, and shows one film once`() = runBlocking {
        val page = all(home, tagged(away)).home()
        // In turns, and the Dune seen furthest.
        assertEquals(listOf("Alien" to 0L, "Heat" to 0L, "Dune" to 9L), page.resume.map { it.name to it.positionMs })
        assertEquals(listOf("Films · home", "Films · away"), page.rows.map { it.library.name })
        assertEquals(2, page.libraries.map { it.id }.toSet().size)
    }
    @Test fun `a server that is off is left out and named, then comes back by itself`() = runBlocking {
        away.gate = CompletableDeferred()
        val server = all(home, tagged(away))
        assertEquals(listOf("Films · home"), server.libraries().map { it.name })
        assertEquals(listOf("away"), server.silent.value)
        val before = server.changes.value
        away.gate!!.complete(Unit)
        withTimeout(2_000) { server.changes.first { it > before } }
        assertEquals(emptyList<String>(), server.silent.value)
        assertEquals(2, server.libraries().size)
    }
    @Test fun `a slow server alone is waited for`() = runBlocking {
        home.error = ServerError.Unreachable()
        away.gate = CompletableDeferred()
        val server = all(home, tagged(away))
        scope.launch { delay(600); away.gate!!.complete(Unit) }
        assertEquals(listOf("Films · away"), server.libraries().map { it.name })
        assertEquals(listOf("home"), server.silent.value)
    }
    @Test fun `an error only when none answers`() {
        home.error = ServerError.Unreachable(); away.error = ServerError.Unreachable()
        assertThrows(ServerError.Unreachable::class.java) { runBlocking { all(home, tagged(away)).home() } }
    }
    @Test fun `what changes on one changes all`() = runBlocking {
        val server = all(home, tagged(away))
        delay(100)
        away.changed()
        withTimeout(2_000) { server.changes.first { it > 0 } }
        Unit
    }
    @Test fun `two servers of one name are told apart`() {
        val emby = Fake(account("1", name = "Maison")); val plex = tagged(Fake(account("2", name = "Maison", kind = ServerKind.PLEX)))
        assertEquals(listOf("Maison (Emby)", "Maison (Plex)"), all(emby, plex).let { s -> s.parts.map(s::label) })
        val other = tagged(Fake(account("1", user = "Léa", name = "Maison")))
        assertEquals(listOf("Maison (u)", "Maison (Léa)"), all(emby, other).let { s -> s.parts.map(s::label) })
    }

    // The same film elsewhere

    @Test fun `the same film is found on the other server`() = runBlocking {
        val copy = all(home, tagged(away)).copies(home.films[1]).single()
        assertEquals("away", copy.server)
        assertEquals("Dune", copy.title.name)
        assertTrue(all(home, tagged(away)).copies(home.films[0]).isEmpty())
    }
    @Test fun `but not when the databases call them two films`() = runBlocking {
        val here = Fake(account("home"), listOf(film("2", "Dune", 2021)), mapOf("2" to Ids(tmdb = 1)))
        val there = Fake(account("away"), listOf(film("2", "Dune", 2020)), mapOf("2" to Ids(tmdb = 2)))
        assertTrue(all(here, tagged(there)).copies(here.films[0]).isEmpty())
    }
    @Test fun `two versions on one server both stay`() {
        val other = ServerTag.of("x|u")
        val list = listOf(film("1", "Dune"), film("2", "Dune"), film(other.on("1"), "DUNE", 2001), film(other.on("2"), "Dune", 1984))
        assertEquals(listOf("1", "2", other.on("2")), TitleCopies.once(list).map { it.id })
        assertEquals(1, TitleCopies.once(listOf(list[0], list[0])).size)
        val episode = Title("5", Kind.EPISODE, "Pilote", seriesName = "Lost", seasonNumber = 1, number = 1)
        assertEquals(1, TitleCopies.once(listOf(episode, episode.copy(id = other.on("9"), name = "Pilot"))).size)
        assertEquals(2, TitleCopies.once(listOf(episode, episode.copy(id = other.on("9"), number = 2))).size)
    }
}
