// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.ChildSafeServer
import com.ari1008.tribune.data.Home
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.PlaybackInfo
import com.ari1008.tribune.data.PlaybackInfoRequest
import com.ari1008.tribune.data.Row
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.SignedIn
import com.ari1008.tribune.data.Sort
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleDetail
import com.ari1008.tribune.data.TitlePage
import com.ari1008.tribune.data.owner
import com.ari1008.tribune.live.SubscriptionLine
import com.ari1008.tribune.live.XtreamReply
import com.ari1008.tribune.recording.isLineFull
import java.lang.reflect.Proxy
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

private val FILMS = Library("1", "Films", Kind.MOVIE)
private fun title(id: String, rating: String?, kind: Kind = Kind.MOVIE, series: String? = null) = Title(id, kind, id, ageRating = rating, seriesId = series)

private class Shelf(val titles: List<Title>) :
    MediaServer by (Proxy.newProxyInstance(MediaServer::class.java.classLoader, arrayOf(MediaServer::class.java)) { _, method, _ -> if (method.name in listOf("getDownloads", "getMusic", "getPhotos")) null else throw UnsupportedOperationException(method.name) } as MediaServer) {
    override val account = Account("http://a.test", "a", "a", "u", "u", "t")
    override val owner get() = account.owner
    override val changes = MutableStateFlow(0)
    override val downloads = none<com.ari1008.tribune.data.ServerDownloads>()
    override val music = none<com.ari1008.tribune.data.MusicSource>()
    override val photos = none<com.ari1008.tribune.data.PhotoSource>()
    val asked = ArrayList<String>()
    var isOff = false
    override suspend fun home() = Home(titles.first(), titles, listOf(Row(FILMS, titles)), listOf(FILMS))
    override suspend fun titles(library: Library, sort: Sort, unwatchedOnly: Boolean, start: Int, limit: Int) = TitlePage(titles.drop(start).take(minOf(limit, 3)), titles.size)
    override suspend fun search(text: String) = titles
    override suspend fun detail(id: String): TitleDetail { asked += id; if (isOff) throw ServerError.Unreachable(); return TitleDetail(titles.first { it.id == id }, emptyList(), emptyList()) }
    override suspend fun playback(id: String, ask: (userId: String) -> PlaybackInfoRequest) = PlaybackInfo()
}
private inline fun <reified T> none() = Proxy.newProxyInstance(T::class.java.classLoader, arrayOf(T::class.java)) { _, _, _ -> null } as T

class ChildSafeTest {
    private val shelf = Shelf(listOf(
        title("horror", "FR-16"), title("cartoon", "FR-TP"), title("unknown", null), title("ten", "FR-10"),
        title("mild", "FR-TP", Kind.EPISODE, "grown"), title("fine", null, Kind.EPISODE, "kids"),
        title("grown", "TV-MA", Kind.SERIES), title("kids", "TV-Y", Kind.SERIES),
    ))
    private val child = ChildSafeServer(shelf, 10)
    private val suits = listOf("cartoon", "ten", "fine", "kids")

    @Test fun `every list holds only what suits`() = runBlocking {
        val home = child.home()
        assertEquals(suits, home.resume.map { it.id })
        assertEquals(suits, home.rows.single().titles.map { it.id })
        assertFalse(home.featured?.id == "horror")
        assertEquals(suits, child.search("x").map { it.id })
    }
    @Test fun `pages and count are those of what shows`() = runBlocking {
        val first = child.titles(FILMS, Sort.TITLE, false, 0, 3)
        assertEquals(4, first.total); assertEquals(suits.take(3), first.titles.map { it.id })
        assertEquals(suits.drop(3), child.titles(FILMS, Sort.TITLE, false, 3, 3).titles.map { it.id })
    }
    @Test fun `a title that is not for them neither opens nor plays`() {
        for (id in listOf("horror", "unknown", "mild", "grown")) {
            assertThrows(id, ServerError.NotFound::class.java) { runBlocking { child.detail(id) } }
            assertThrows(id, ServerError.NotFound::class.java) { runBlocking { child.playback(id) { error("not asked") } } }
        }
        runBlocking { child.playback("cartoon") { error("not asked") } }
    }
    @Test fun `an episode keeps its series' rating, and is hidden while that is not known`() = runBlocking {
        assertEquals("TV-Y", child.detail("fine").title.ageRating)
        val other = ChildSafeServer(shelf.also { it.isOff = true }, 10)
        assertFalse(other.search("x").any { it.id == "fine" })
        shelf.isOff = false
        assertTrue(other.search("x").any { it.id == "fine" })
    }
    @Test fun `the series is asked once`() = runBlocking {
        child.search("x"); child.search("y"); child.home()
        assertEquals(listOf("grown", "kids"), shelf.asked.sorted())
    }

    @Test fun `someone's own user replaces the shared one on that server only`() {
        fun user(server: String, user: String) = Account("http://$server.test", server, server, user, user, "t")
        val home = SignedIn(listOf(user("a", "me"), user("b", "me")))
        assertEquals(listOf("lea", "me"), home.seenBy(listOf(user("a", "lea"), user("gone", "lea"))).map { it.userId })
        assertEquals(home.accounts, home.seenBy(emptyList()))
        assertEquals("two of my users are one of theirs", 1, SignedIn(listOf(user("a", "me"), user("a", "me2"))).seenBy(listOf(user("a", "lea"))).size)
    }

    @Test fun `the line is taken when the panel counts as many streams as allowed`() {
        assertEquals(1, XtreamReply.linesInUse("""{"user_info":{"username":"u","active_cons":"1","max_connections":"1"}}"""))
        assertNull(XtreamReply.linesInUse("""{"user_info":{}}""")); assertNull(XtreamReply.linesInUse("oops"))
        assertTrue(isLineFull(1, 1)); assertFalse(isLineFull(1, 2)); assertFalse(isLineFull(null, 1)); assertFalse(isLineFull(3, null))
        val line = SubscriptionLine()
        assertFalse(line.isOurs(1_000_000))
        line.touch(1_000_000)
        assertTrue(line.isOurs(1_044_000)); assertFalse(line.isOurs(1_046_000))
    }
}
