// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.live.BackupGuide
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.ChannelArchive
import com.ari1008.tribune.live.ChannelFailover
import com.ari1008.tribune.live.ChannelName
import com.ari1008.tribune.live.CountryLineup
import com.ari1008.tribune.live.FolderChoice
import com.ari1008.tribune.live.FreeGuides
import com.ari1008.tribune.live.GuideBlend
import com.ari1008.tribune.live.GuideMatcher
import com.ari1008.tribune.live.LiveChoices
import com.ari1008.tribune.live.Playlist
import com.ari1008.tribune.live.Programme
import com.ari1008.tribune.live.Quality
import com.ari1008.tribune.live.Replay
import com.ari1008.tribune.live.ReplayId
import com.ari1008.tribune.live.StreamWatch
import com.ari1008.tribune.live.XtreamReply
import com.ari1008.tribune.live.LiveSource
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LiveRulesTest {
    private fun channel(name: String, group: String? = null, id: String = "$group/$name", logo: String? = null, archive: ChannelArchive? = null) = Channel(id, name, logo, group, null, listOf(name), archive = archive)
    private val hour = 3_600_000L
    private val noon = 1_798_200_000_000L // 2026-12-25 12:00 UTC

    @Test fun `names are taken apart`() {
        fun read(name: String) = ChannelName(name).let { Triple(it.station, it.country, it.quality) }
        assertEquals(Triple("tf1", "fr", Quality.FULL_HD), read("FR: TF1 FHD"))
        assertEquals(Triple("tf1", "fr", Quality.HD), read("|FR| TF1 ᴴᴰ"))
        assertEquals(Triple("bbcone", "gb", Quality.ULTRA_HD), read("[UK] BBC One UHD HEVC"))
        assertEquals(Triple("canalplus", null, Quality.SD), read("Canal+ SD"))
        assertEquals(Triple("ligue1plus", "fr", null), read("FR - Ligue 1+"))
        assertEquals("hd1", ChannelName("HD1").station)
        assertEquals("beinsport1", ChannelName("beIN Sports 1").station)
        assertEquals("gulli" to "fr", ChannelName.of(channel("ENF| GULLI", "FR| ENFANTS")).let { it.station to it.country })
        assertEquals("CANAL+ SPORT", ChannelName.title("FR| CANAL+ SPORT FHD ᴿᴬᵂ"))
        assertEquals("CANAL+ SPORT FHD", channel("FR| CANAL+ SPORT FHD ᴿᴬᵂ").title)
        assertEquals("Mon sport", channel("FR| CANAL+ SPORT FHD").renamed("Mon sport").title)
        assertEquals("kr", ChannelName.countryOfFolder("SK| SOUTH KOREA"))
        assertEquals("fr", ChannelName.countryOfFolder("FR | Généralistes"))
        assertNull(ChannelName.countryOfFolder("Cinéma"))
        assertEquals("us", ChannelName.countryOfGuideId("ESPN.us2"))
    }

    @Test fun `countries show each station once, in the order people know`() {
        val lineup = CountryLineup(listOf(
            channel("FR: M6 HD", "FR | TNT"), channel("FR: TF1 HD", "FR | TNT", logo = "4k"), channel("FR: TF1 4K", "FR | 4K", logo = "tf1"), channel("FR: Inconnue", "FR | TNT", logo = "4k"),
            channel("UK: BBC 1", "UK"), channel("RTL", "DE | Alle"), channel("Mystère", "Divers"), channel("FR: PPV 3", "FR | PPV"),
        ), listOf("fr"), Locale.FRANCE)
        assertEquals(listOf("fr", "gb", "de", null), lineup.countries.map { it.code })
        val france = lineup.countries[0].stations
        assertEquals(listOf("TF1", "M6", "Inconnue"), france.map { it.name })
        assertEquals(listOf("FR: TF1 4K", "FR: TF1 HD"), france[0].copies.map { it.name })
        assertEquals("tf1", france[0].logo)
        // The best picture is shown, and the copy that keeps the past serves the replay.
        val keeper = channel("FR: TF1 HD", "FR", id = "hd", archive = ChannelArchive(3))
        val shown = CountryLineup(listOf(channel("FR: TF1 4K", "FR", id = "4k"), keeper), listOf("fr"), Locale.FRANCE).channels("fr").single()
        assertEquals(listOf("4k", "hd", "TF1"), listOf(shown.id, shown.replayId, shown.title)); assertEquals(3, shown.archive?.days)
        assertEquals("BBC One", lineup.countries[1].stations[0].name)
        assertEquals("Allemagne", lineup.countries[2].name(Locale.FRANCE))
        assertEquals("🇫🇷", lineup.countries[0].flag)
        assertEquals(listOf("fr"), CountryLineup.homeCountries(Locale.FRANCE))
    }

    @Test fun `the past is asked as each provider names it`() {
        val live = "http://h:8080/live/me/p%2Fw/12.ts"
        val stop = noon + hour
        assertEquals("http://h:8080/timeshift/me/p%2Fw/60/2026-12-25:13-00/12.ts", ChannelArchive(3).address(live, noon, stop, stop, "Europe/Paris"))
        assertEquals("http://h:8080/timeshift/me/p%2Fw/60/2026-12-25:12-00/12.ts", ChannelArchive(3).address("http://h:8080/me/p%2Fw/12.ts", noon, stop, stop, "nowhere"))
        val s = noon / 1000
        assertEquals("http://h/a.m3u8?k=1&utc=$s&lutc=${s + 3600}", ChannelArchive.of("shift", "2", null)!!.address("http://h/a.m3u8?k=1", noon, stop, stop, null))
        assertEquals("http://h/2026/12/25/12-00-00?d=3600&s=$s", ChannelArchive.of("default", null, "http://h/{Y}/{m}/{d}/{H}-{M}-{S}?d={duration}&s=\${start}")!!.address("x", noon, stop, stop, null))
        assertNull(ChannelArchive.of("default", "3", null)); assertNull(ChannelArchive.of(null, "3", null)); assertNull(ChannelArchive.of("xc", "0", null))
        assertTrue(ChannelArchive(1).covers(noon, noon + hour)); assertFalse(ChannelArchive(1).covers(noon, noon + 25 * hour)); assertFalse(ChannelArchive(1).covers(noon + 1, noon))
        for (archive in listOf(ChannelArchive(3), ChannelArchive(1, "a\nb"), ChannelArchive(2, "x", true))) assertEquals(archive, ChannelArchive.read(archive.saved()))
    }

    @Test fun `a jump opens a replay again at the minute before`() {
        val replay = Replay(channel("a", archive = ChannelArchive(1)), "t", noon, noon + hour, "http://h/live/u/p/1.ts", null)
        assertEquals(20 * 60_000L, replay.opened(20 * 60_000L + 42_000, noon + 2 * hour)!!.second)
        assertTrue(replay.opened(20 * 60_000L, noon + 2 * hour)!!.first.contains("/40/2026-12-25:12-20/"))
        assertEquals(59 * 60_000L, replay.opened(5 * hour, noon + 2 * hour)!!.second)
        // Thirty seconds ahead in the minute that plays: the next one.
        val target = replay.reopening(90_000, 80_000, noon + 2 * hour)!!
        assertEquals(120_000L, replay.opened(target, noon + 2 * hour)!!.second)
        assertNull(replay.reopening(hour - 1_000, hour - 30_000, noon + 2 * hour))
        // Still on: what was shown so far.
        assertTrue(replay.opened(0, noon + 10 * 60_000)!!.first.contains("/10/"))
        val id = ReplayId("a:b|c", 5, 6, "Un titre : deux")
        assertEquals(id, ReplayId.read("$id")); assertNull(ReplayId.read("rec:5"))
    }

    @Test fun `lists and panels say what can be seen again`() {
        val list = Playlist.read("#EXTM3U\n#EXTINF:-1 catchup=\"append\" catchup-days=\"5\" catchup-source=\"?u={utc}\",A\nhttp://h/a\n#EXTINF:-1,B\nhttp://h/b\n".byteInputStream()).channels
        assertEquals(ChannelArchive(5, "?u={utc}"), list[0].archive); assertNull(list[1].archive)
        val panel = XtreamReply.channels("""[{"stream_id":1,"name":"A","tv_archive":"1","tv_archive_duration":"7"},{"stream_id":2,"name":"B","tv_archive":0}]""".byteInputStream(), emptyMap())
        assertEquals(7, panel[0].archive?.days); assertNull(panel[1].archive)
        val account = XtreamReply.account(LiveSource("http://h", "u", "p"), """{"user_info":{"auth":1},"server_info":{"timezone":"Europe/Paris"}}""", 0)
        assertEquals("Europe/Paris", account.zone)
    }

    @Test fun `another copy takes over, each once`() {
        val hd = channel("FR: TF1 HD", "A"); val fhd = channel("FR: TF1 FHD", "A"); val sd = channel("FR: TF1 SD", "A"); val other = channel("FR: TF1 HD", "B")
        val copies = listOf(fhd, hd, sd, other)
        val failover = ChannelFailover()
        assertEquals(other, failover.next(hd, ChannelFailover.Cut.STOPPED, copies))
        assertEquals(fhd, failover.next(other, ChannelFailover.Cut.STOPPED, copies))
        assertEquals(sd, failover.next(fhd, ChannelFailover.Cut.STOPPED, copies))
        assertNull(failover.next(sd, ChannelFailover.Cut.STOPPED, copies))
        failover.reset()
        assertEquals(sd, failover.next(hd, ChannelFailover.Cut.TOO_SLOW, copies))
        failover.reset()
        assertNull(failover.next(hd, ChannelFailover.Cut.BUSY, copies))
    }

    @Test fun `a stream that catches its breath is not left`() {
        var now = 0L
        fun StreamWatch.run(seconds: Int, playing: Boolean, paused: Boolean = false) = (1..seconds).mapNotNull { now += 1000; look(playing, paused, now) }
        assertEquals(listOf(StreamWatch.Verdict.TOO_SLOW), StreamWatch().run(20, false))
        assertTrue(StreamWatch(1).run(12, false).isEmpty())
        val watch = StreamWatch()
        assertTrue(watch.run(30, true).isEmpty()); assertTrue(watch.run(4, false).isEmpty()); assertTrue(watch.run(30, true).isEmpty())
        assertEquals(listOf(StreamWatch.Verdict.TOO_SLOW), watch.run(7, false))
        assertTrue(watch.run(60, false, paused = true).isEmpty())
        assertEquals(listOf(StreamWatch.Verdict.STEADY), watch.run(70, true))
    }

    @Test fun `a second guide fills the holes of the first`() {
        fun p(start: Double, stop: Double, title: String, about: String? = null) = Programme((start * hour).toLong(), (stop * hour).toLong(), title, about = about)
        val tf1 = channel("FR: TF1 HD")
        val first = listOf(p(1.0, 2.0, "Un"), p(3.0, 4.0, "No information"), p(5.0, 6.0, "Cinq", "a"))
        val second = listOf(p(1.0, 2.05, "Un, long", "b"), p(2.05, 5.5, "Entre", "c"))
        assertEquals(listOf(p(1.0, 2.0, "Un, long", "b"), p(2.05, 5.0, "Entre", "c"), p(5.0, 6.0, "Cinq", "a")), GuideBlend.blend(first, second, tf1))
        assertEquals(second, GuideBlend.blend(listOf(p(0.0, 24.0, "TF1")), second, tf1))
        assertEquals(first, GuideBlend.blend(first, emptyList(), tf1))
    }

    @Test fun `a guide's channel is found by the place its viewers know`() {
        val guide = GuideMatcher(mapOf("BBCOne.uk" to listOf("BBC One London"), "beIN1.tr" to listOf("beIN Sports 1"), "Equipe.fr" to listOf("La Chaîne L'Équipe")))
        assertEquals(listOf("BBCOne.uk"), guide.ids(listOf("BBC 1 HD"), "gb"))
        assertEquals(listOf("Equipe.fr"), guide.ids(listOf("FR: L'Equipe HD")))
        assertTrue(guide.ids(listOf("beIN Sports 1"), "fr").isEmpty())
    }

    @Test fun `folders are read as chosen`() {
        val all = FolderChoice()
        assertTrue(all.reads("UK | Sport"))
        var choice = FolderChoice(isOn = true).withCountry("fr", true)
        assertTrue(choice.reads("FR | Info")); assertFalse(choice.reads("UK | Sport")); assertTrue(choice.reads("Cinéma"))
        choice = choice.withFolder("UK | Sport", true).withFolder("FR | Info", false).withFolder("Cinéma", false)
        assertTrue(choice.reads("UK | Sport")); assertFalse(choice.reads("FR | Info")); assertFalse(choice.reads("Cinéma"))
        assertEquals(emptySet<String>(), choice.withFolder("UK | Sport", false).added)
        assertEquals(setOf("Cinéma"), choice.withCountry("fr", true).removed)
        assertEquals(FolderChoice(), choice.copy(isOn = false).effective)
    }

    @Test fun `lists, names and pins`() {
        assertNull(LiveChoices().withList("  ", null))
        var c = LiveChoices().withList(" Sport ", "a")!!
        val list = c.lists.single()
        assertEquals("Sport" to listOf("a"), list.name to list.channels)
        c = c.toggled("gone", list.id).toggled("b", list.id)
        assertEquals(listOf("b", "gone", "a"), c.moved("b", list.id, -1, listOf("a", "b")).lists[0].channels)
        assertEquals(c, c.moved("a", list.id, -1, listOf("a", "b")))
        assertEquals(listOf("gone", "b"), c.toggled("a", list.id).lists[0].channels)
        val tf1 = channel("FR: TF1", id = "xc1")
        assertEquals(mapOf("xc1" to "La une"), c.renamed(tf1, "La une ").names)
        assertTrue(c.renamed(tf1, "La une").renamed(tf1, " ").names.isEmpty())
        assertEquals(listOf("A"), c.pinned("A").pins); assertTrue(c.pinned("A").pinned("A").pins.isEmpty())
        assertEquals(listOf("de", "it"), LiveChoices(countries = listOf("it")).looking(setOf("de", "it")).countries)
    }

    @Test fun `public guides serve the countries that are there`() {
        assertEquals(listOf("fr", "fr", "it"), FreeGuides.of(setOf("fr", "it"), listOf("it", "de")).map { it.country })
        assertTrue(FreeGuides.of(setOf("it"), emptyList()).isEmpty())
        assertEquals("exemple.fr", BackupGuide.of(" ", "exemple.fr/guide.xml?password=x")!!.name)
        assertFalse(BackupGuide.of("", "exemple.fr/guide.xml?password=x")!!.key.contains("x="))
        assertNull(BackupGuide.of("a", " "))
    }
}
