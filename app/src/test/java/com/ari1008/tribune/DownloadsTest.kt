package com.ari1008.tribune

import com.ari1008.tribune.downloads.Pieces
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.downloads.Conversion
import com.ari1008.tribune.downloads.Download
import com.ari1008.tribune.downloads.DownloadRules
import com.ari1008.tribune.downloads.DownloadState
import com.ari1008.tribune.downloads.Seen
import com.ari1008.tribune.downloads.Trouble
import com.ari1008.tribune.locks.AdultShield
import com.ari1008.tribune.player.BesideText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DownloadsTest {
    private fun episode(season: Int, number: Int, played: Boolean = false, show: String = "s") =
        Title("$show-$season-$number", Kind.EPISODE, "", seriesId = show, seasonNumber = season, number = number, played = played)
    private fun kept(title: Title, state: DownloadState = DownloadState.DONE, owner: String = "me") = Download(title.id, owner, title, state = state)

    @Test fun nextEpisodesFollowTheLastOneSeen() {
        val all = listOf(episode(0, 1), episode(1, 1, played = true), episode(1, 2), episode(2, 1), episode(1, 3, played = true), episode(2, 2))
        assertEquals(listOf("s-2-1", "s-2-2"), DownloadRules.next(all, 5).map { it.id })
        assertEquals(listOf("s-2-1"), DownloadRules.next(all, 1).map { it.id })
    }

    @Test fun nextEpisodesGoBackToThoseNeverSeenOnceTheLastIsSeen() {
        val all = listOf(episode(1, 1), episode(1, 2, played = true))
        assertEquals(listOf("s-1-1"), DownloadRules.next(all, 3).map { it.id })
    }

    @Test fun theNextDownloadIsOfTheSameSeriesAndAccountAndIsWhole() {
        val here = episode(1, 1)
        val all = listOf(kept(episode(1, 2), DownloadState.RUNNING), kept(episode(1, 2, show = "x")), kept(episode(1, 3), owner = "other"), kept(episode(2, 1)), kept(episode(1, 4)))
        assertEquals("s-1-4", DownloadRules.after(here, "me", all)?.id)
        assertNull(DownloadRules.after(episode(2, 1), "me", all))
    }

    @Test fun aPanelThatRefusesIsAskedLessAndLess() {
        assertEquals(listOf(30_000L, 60_000L, 120_000L, 240_000L, 480_000L, 600_000L), (1..6).map(DownloadRules::refusalWaitMs))
    }

    @Test fun onlyARealRefusalEndsADownload() {
        assertNull(DownloadRules.trouble(503)); assertNull(DownloadRules.trouble(429)); assertNull(DownloadRules.trouble(408))
        assertEquals(Trouble.GONE, DownloadRules.trouble(404)); assertEquals(Trouble.NOT_ALLOWED, DownloadRules.trouble(403)); assertEquals(Trouble.SIGNED_OUT, DownloadRules.trouble(401))
    }

    @Test fun theWholeSizeIsReadFromARange() {
        assertEquals(1000L, DownloadRules.total(206, "bytes 400-999/1000", 600))
        assertEquals(1000L, DownloadRules.total(200, null, 1000))
        assertNull(DownloadRules.total(206, "bytes 400-999/*", 600))
    }

    @Test fun whatWasWatchedIsToldOnceWithTheLatestPlace() {
        val first = Seen("me", "a", 1000, 9000, true, at = 10)
        val all = DownloadRules.note(listOf(first, Seen("me", "b", 5, 9, false, 1)), Seen("me", "a", 2000, 9000, false, at = 20))
        assertEquals(2, all.size)
        assertEquals(Seen("me", "a", 2000, 9000, true, at = 20), all.last())
        assertEquals(2000L, DownloadRules.note(all, first.copy(isPlayed = false)).last().positionMs)
    }

    @Test fun filesOfNoDownloadAreRemoved() {
        assertEquals(listOf("gone.mkv"), DownloadRules.orphans(listOf("s-1-1.mkv", "s-1-1.poster", "gone.mkv"), listOf(kept(episode(1, 1)))))
    }

    @Test fun anAdultFileStaysBehindTheLock() {
        val film = Download("1", "iptv|1", Title("iptv:m1", Kind.MOVIE, "x"), folders = listOf("XXX"))
        val shut = AdultShield(false, setOf("XXX"))
        assertTrue(film.isHidden(shut)); assertFalse(film.isHidden(shut.copy(isOpen = true)))
        assertTrue(film.copy(folders = listOf("Drame"), isAdult = true).isHidden(shut))
        assertFalse(film.copy(folders = listOf("Drame")).isHidden(shut))
    }

    @Test fun aConversionCountsForHalf() {
        val file = kept(episode(1, 1), DownloadState.PREPARING).copy(job = Conversion("1", "2"), prepared = 50)
        assertEquals(0.25f, file.overall, 0.001f)
        assertEquals(0.75f, file.copy(received = 50, total = 100).overall, 0.001f)
    }

    @Test fun subtitlesAreToldApartByWhatTheyHold() {
        assertEquals("text/vtt", BesideText.mime("\uFEFFWEBVTT\n"))
        assertEquals("text/x-ssa", BesideText.mime("[Script Info]\nTitle: x"))
        assertEquals("application/x-subrip", BesideText.mime("1\n00:00:01,000 --> 00:00:02,000\nx"))
        assertNull(BesideText.mime("<html>"))
    }

    @Test fun aFilmInPiecesCountsThem() {
        val file = kept(episode(1, 1), DownloadState.RUNNING).copy(pieces = Pieces(5, 20, 1000), received = 1000)
        assertEquals(0.25f, file.overall, 0.001f)
        assertEquals(4000L, file.pieces!!.expected)
        assertEquals(null, Pieces(2, 20, 400).expected)
        assertEquals(0f, file.copy(pieces = Pieces()).overall, 0.001f)
    }
}
