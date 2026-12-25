// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.live.AdultContent
import com.ari1008.tribune.live.GuideMatcher
import com.ari1008.tribune.live.GuideReader
import com.ari1008.tribune.live.LiveError
import com.ari1008.tribune.live.LiveSource
import com.ari1008.tribune.live.Playlist
import com.ari1008.tribune.live.Programme
import com.ari1008.tribune.live.XtreamReply
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.zip.GZIPOutputStream

class LiveTest {
    private val source = LiveSource("http://tv.example:8080/", "me", "a/b c")

    // The source

    @Test fun `a pasted link fills in the login`() {
        val made = LiveSource.xtream("http://tv.example:8080/get.php?username=me&password=secret&type=m3u_plus&output=ts", "", "")!!
        assertEquals("http://tv.example:8080/", made.address)
        assertEquals("me", made.username)
        assertEquals("secret", made.password)
        assertEquals("http://tv.example:8080/live/me/secret/12.ts", made.stream("12"))
    }

    @Test fun `a panel inside a folder keeps it`() {
        assertEquals("http://tv.example/panel/live/me/x/1.ts", LiveSource.xtream("tv.example/panel/player_api.php", "me", "x")!!.stream("1"))
    }

    @Test fun `a login with a slash does not change the path`() {
        assertEquals("http://tv.example:8080/live/me/a%2Fb%20c/7.ts", source.stream("7"))
    }

    @Test fun `no login, no source`() = assertNull(LiveSource.xtream("tv.example", "me", ""))

    // The panel

    @Test fun `an account in every shape`() {
        val now = 1_000_000_000_000L
        val text = XtreamReply.account(source, """{"user_info":{"auth":"1","status":"Active","exp_date":"2000000000","max_connections":"1","allowed_output_formats":["m3u8"]}}""", now)
        assertEquals("m3u8", text.format); assertEquals(1, text.connections); assertEquals(2_000_000_000_000, text.expiresAt)
        val numbers = XtreamReply.account(source, """{"user_info":{"auth":1,"status":"Active","exp_date":null,"max_connections":0,"allowed_output_formats":["m3u8","ts"]}}""", now)
        assertEquals("ts", numbers.format); assertNull(numbers.connections); assertNull(numbers.expiresAt)
    }

    @Test fun `a refused account says why, never with the reply`() {
        fun reply(user: String) = """{"user_info":{"password":"secret",$user}}"""
        assertThrows(LiveError.WrongLogin::class.java) { XtreamReply.account(source, reply("\"auth\":0"), 0) }
        assertThrows(LiveError.Expired::class.java) { XtreamReply.account(source, reply("\"auth\":1,\"status\":\"Expired\""), 0) }
        assertThrows(LiveError.Expired::class.java) { XtreamReply.account(source, reply("\"auth\":1,\"exp_date\":5"), 6_000) }
        val banned = assertThrows(LiveError.Blocked::class.java) { XtreamReply.account(source, reply("\"auth\":1,\"status\":\"Banned\""), 0) }
        assertFalse("secret" in "$banned ${banned.message}")
        assertThrows(LiveError.NotAList::class.java) { XtreamReply.account(source, "<html>secret</html>", 0) }
    }

    @Test fun `channels follow the folders and lose radios and headers`() {
        val folders = XtreamReply.categories("""[{"category_id":"2","category_name":"FR"},{"category_id":1,"category_name":"UK"}]""".byteInputStream())
        val list = XtreamReply.channels(
            """[{"num":1,"name":"BBC","stream_id":10,"category_id":"1"},{"num":"2","name":"##### FR #####","stream_id":11,"category_id":"2"},
            {"num":3,"name":"TF1","stream_id":"12","category_id":2,"epg_channel_id":"TF1.fr","stream_icon":""},{"name":"R","stream_id":13,"stream_type":"radio_streams"},
            {"name":"A","stream_id":14,"is_adult":"1"},{"name":"Lost","stream_id":15,"category_id":null}]""".byteInputStream(), folders,
        )
        assertEquals(listOf("TF1", "BBC", "A", "Lost"), list.map { it.name })
        assertEquals(listOf("A"), list.filter { it.isAdult }.map { it.name })
        assertEquals(listOf("TF1.fr", "TF1"), list[0].guideNames)
        assertEquals("FR", list[0].group); assertNull(list[0].logo); assertNull(list[0].url)
    }

    @Test fun `an empty list has many shapes`() {
        for (reply in listOf("[]", "{}", "false", "null")) assertTrue(XtreamReply.channels(reply.byteInputStream(), emptyMap()).isEmpty())
        assertThrows(LiveError.NotAList::class.java) { XtreamReply.channels("<html>".byteInputStream(), emptyMap()) }
    }

    @Test fun `a list cut short keeps its start`() {
        assertEquals(1, XtreamReply.channels("""[{"name":"TF1","stream_id":1},{"name":"Fr""".byteInputStream(), emptyMap()).size)
    }

    // The M3U list

    @Test fun `a list with everything in it`() {
        val list = Playlist.read(("\uFEFF#EXTM3U url-tvg=\"http://g.example/a.xml.gz,http://g.example/b.xml\"\n" +
            "#EXTINF:-1 tvg-id=\"TF1.fr\" tvg-logo=\"http://l/1.png\" group-title=\"L'info, FR\",TF1, HD\r\nhttp://s/1\r\n" +
            "#EXTINF:-1 tvg-chno=5,Five\n#EXTGRP:Kids\n#EXTVLCOPT:x=y\nhttp://s/2|User-Agent=My%20App&Referer=http://r/\n" +
            "#EXTINF:-1,File\nfile:///data/secret\n#EXTINF:-1 tvg-id=\"TF1.fr\" group-title=\"L'info, FR\",TF1, HD\nhttps://s/3\n").byteInputStream())
        assertEquals("http://g.example/a.xml.gz", list.guide)
        assertEquals(listOf("TF1, HD", "Five", "TF1, HD"), list.channels.map { it.name })
        assertEquals("L'info, FR", list.channels[0].group)
        assertEquals("Kids", list.channels[1].group); assertEquals(5, list.channels[1].number)
        assertEquals(mapOf("User-Agent" to "My App", "Referer" to "http://r/"), list.channels[1].headers)
        assertEquals(3, list.channels.map { it.id }.toSet().size)
    }

    @Test fun `a header cannot carry another one`() = assertTrue(Playlist.stream("http://s/1|User-Agent=a%0D%0AX: b")!!.second.isEmpty())

    @Test fun `a page is not a list`() { assertThrows(LiveError.NotAList::class.java) { Playlist.read("<!doctype html>".byteInputStream()) } }

    // The guide

    private val guide = """<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE tv SYSTEM "http://evil.example/xmltv.dtd"><tv>
        <channel id="TF1.fr"><display-name>TF1</display-name></channel><channel id="x"><display-name>X</display-name></channel>
        <programme channel="TF1.fr" start="20261225200000 +0100" stop="20261225210000 +0100"><title>Journal &amp; météo</title><desc>Un
          jour</desc><icon src="http://p/1.jpg"/></programme>
        <programme channel="x" start="20261225200000 +0100" stop="20261225210000 +0100"><title>Non</title></programme>
        <programme channel="TF1.fr" start="20261225210000 +0100"><title>Film</title></programme>
        <programme channel="TF1.fr" start="20261225230000 +0100"><title>Fin</title></programme>"""

    private fun read(bytes: ByteArray): List<Programme> {
        val found = ArrayList<Programme>()
        GuideReader(0, Long.MAX_VALUE, { assertEquals(listOf("TF1"), it["TF1.fr"]); setOf("TF1.fr") }) { _, p -> found += p }.read(bytes.inputStream())
        return found
    }

    @Test fun `a guide keeps the wanted channels and closes what is open`() {
        val found = read("$guide</tv>".toByteArray())
        assertEquals(listOf("Journal & météo", "Film", "Fin"), found.map { it.title })
        assertEquals("Un jour", found[0].about); assertEquals("http://p/1.jpg", found[0].picture)
        assertEquals(GuideReader.time("20261225220000 +0000"), found[1].stop)
    }

    @Test fun `a packed guide and one cut short`() {
        val packed = ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write("$guide</tv>".toByteArray()) } }.toByteArray()
        assertEquals(3, read(packed).size)
        assertEquals("Journal & météo", read("$guide<programme chan".toByteArray()).first().title)
    }

    @Test fun `times`() {
        assertEquals(0L, GuideReader.time("19700101000000"))
        assertEquals(1_798_228_800_000 - 3_600_000, GuideReader.time("20261225200000 +0100")!! + 0L)
        assertEquals(951_782_400_000, GuideReader.time("20000229"))
        assertNull(GuideReader.time("soon"))
    }

    // Names

    @Test fun `the guide is found by name but never in another country`() {
        val names = GuideMatcher(mapOf("TF1.fr" to listOf("TF1"), "RTL.de" to listOf("RTL"), "BBC1.uk" to listOf("BBC One"), "DISCOVERY.fr" to emptyList(), "DISCOVERY.pl" to emptyList()))
        assertEquals("TF1.fr", names.ids(listOf("FR: TF1 FHD")).first())
        assertEquals("TF1.fr", names.ids(listOf("tf1.FR", "nothing")).first())
        assertEquals("BBC1.uk", names.ids(listOf("|UK| BBC One HD")).first())
        assertTrue(names.ids(listOf("FR: RTL HD")).isEmpty())
        assertTrue(names.ids(listOf("Discovery HD")).isEmpty())
        assertEquals(listOf("DISCOVERY.fr"), names.ids(listOf("FR - Discovery")))
    }

    @Test fun `folders for adults`() {
        for (name in listOf("XXX", "FR | Adultes", "For Adults 18+", "Érotique", "PORNHUB")) assertTrue(name, AdultContent.isNamed(name))
        for (name in listOf("Adult Swim", "Young Adult", "Sans adulte", "Kids", "Essex")) assertFalse(name, AdultContent.isNamed(name))
    }
}
