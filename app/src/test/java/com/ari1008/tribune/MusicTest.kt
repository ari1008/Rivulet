// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.Device
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.LyricLine
import com.ari1008.tribune.data.MusicFilter
import com.ari1008.tribune.data.MusicSort
import com.ari1008.tribune.data.PlexServer
import com.ari1008.tribune.data.PlexRoute
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.Slice
import com.ari1008.tribune.data.Song
import com.ari1008.tribune.data.SoundFormats
import com.ari1008.tribune.data.all
import com.ari1008.tribune.data.asSong
import com.ari1008.tribune.data.asTitle
import com.ari1008.tribune.data.lyricsOf
import com.ari1008.tribune.music.Crossfade
import com.ari1008.tribune.music.SongQueue
import kotlin.random.Random
import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class SongQueueTest {
    private val songs = ('a'..'f').map { Song("$it", "$it") }
    private fun names(queue: SongQueue) = queue.songs.joinToString("") { it.song.id }

    @Test fun `shuffling leaves what was heard, and undoing it finds the song in its place`() {
        val queue = SongQueue.start(songs, 2)
        val mixed = queue.shuffled(Random(4))
        assertEquals("abc", names(mixed).take(3))
        assertEquals("def", names(mixed).drop(3).toSortedSet().joinToString(""))
        val later = mixed.at(mixed.songs[4].key)
        assertEquals("abcdef", names(later.inOrder()))
        assertEquals(later.current, later.inOrder().current)
        assertFalse(later.inOrder().isShuffled)
    }
    @Test fun `a list started shuffled can be put back in order`() {
        val queue = SongQueue.startShuffled(songs, Random(1))
        assertEquals(0, queue.index)
        assertEquals("abcdef", names(queue.inOrder()))
        assertEquals(queue.current, queue.inOrder().current)
    }
    @Test fun `songs are added next or last, the same one twice`() {
        val queue = SongQueue.start(songs, 1).add(listOf(songs[0]), next = true).add(listOf(songs[0]), next = false)
        assertEquals("abacdefa", names(queue))
        assertEquals(8, queue.songs.map { it.key }.toSet().size)
        assertEquals("b", queue.current?.song?.id)
        assertEquals("a", names(SongQueue().add(listOf(songs[0]), next = true)))
    }
    @Test fun `what is added while shuffled stays once in order`() {
        val queue = SongQueue.start(songs, 1).shuffled(Random(2)).add(listOf(Song("x", "x")), next = true).add(listOf(Song("y", "y")), next = false)
        assertEquals("x", queue.upcoming.first().song.id)
        assertEquals("abxcdefy", names(queue.inOrder()))
    }
    @Test fun `what plays is neither removed nor moved`() {
        val queue = SongQueue.start(songs, 2)
        assertEquals(queue, queue.remove(queue.current!!.key))
        assertEquals(queue, queue.move(queue.current!!.key, 1))
        assertEquals(queue, queue.move(queue.songs[3].key, -1))
        assertEquals("abcedf", names(queue.move(queue.songs[4].key, -1)))
        val shorter = queue.remove(queue.songs[0].key)
        assertEquals("c", shorter.current?.song?.id)
        assertEquals("bcdef", names(shorter))
    }
    @Test fun `the line being sung`() {
        val lines = listOf(LyricLine(1000, "a"), LyricLine(5000, "b"))
        assertEquals(listOf(-1, 0, 0, 1), listOf(0L, 1000L, 4000L, 9000L).map { SongQueue.line(lines, it) })
    }
}

class MusicTest {
    private val web = MockWebServer()
    private val device = Device("d1", "TV")
    private val asked = java.util.Collections.synchronizedList(mutableListOf<RecordedRequest>())
    private val answers = java.util.concurrent.ConcurrentHashMap<String, String>()
    private val formats = SoundFormats(listOf("mp3", "flac"), listOf("mp3", "flac", "pcm"))
    private val library = Library("L", "Musique", Kind.MUSIC)

    @Before fun start() {
        web.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                asked += request
                return answers[request.url.encodedPath]?.let { MockResponse(body = it) } ?: MockResponse(code = 404)
            }
        }
        web.start()
    }
    @After fun stop() = web.close()
    private val address get() = "http://${web.hostName}:${web.port}"
    private fun emby(kind: ServerKind = ServerKind.EMBY) = EmbyServer(Account(address, "s", "Salon", "u1", "ana", "secret", kind), device, OkHttpClient()).music

    @Test fun `each key of a sort has its own direction`() {
        answers["/Users/u1/Items"] = """{"Items":[{"Id":"a","Name":"Brume","Type":"MusicAlbum","AlbumArtist":"Nora","AlbumArtists":[{"Id":"r","Name":"Nora"}],"ImageTags":{}}],"TotalRecordCount":7}"""
        val page = runBlocking { emby().albums(library, MusicFilter(MusicSort.YEAR, favorites = true), 0) }
        assertEquals(7, page.total)
        assertEquals("r", page.items.single().artistId)
        asked.last().url.run {
            assertEquals("ProductionYear,SortName", queryParameter("SortBy")); assertEquals("Descending,Ascending", queryParameter("SortOrder")); assertEquals("IsFavorite", queryParameter("Filters"))
        }
    }
    @Test fun `a song takes the cover of its album`() {
        answers["/Users/u1/Items"] = """{"Items":[{"Id":"t","Name":"Départ","Type":"Audio","AlbumId":"al","AlbumPrimaryImageTag":"z","ArtistItems":[{"Id":"g","Name":"Invité"}],"AlbumArtists":[{"Id":"r","Name":"Nora"}],"RunTimeTicks":400000000}]}"""
        val song = runBlocking { emby().songsOf("r") }.single()
        assertTrue(song.picture!!.address.contains("/Items/al/Images/Primary"))
        assertEquals("Invité" to "r", song.artist to song.artistId)
        assertEquals(40_000, song.durationMs)
    }
    @Test fun `a file this device reads is not converted`() {
        answers["/Items/t/PlaybackInfo"] = """{"PlaySessionId":"p","MediaSources":[{"Id":"m","Container":"flac","SupportsDirectPlay":true}]}"""
        val stream = runBlocking { emby().stream("t", formats, convert = false) }
        assertTrue(stream.url.contains("/Audio/t/stream.flac?static=true"))
        assertFalse(stream.isConverted)
    }
    @Test fun `any other is, and so is one that failed`() {
        answers["/Items/t/PlaybackInfo"] = """{"PlaySessionId":"p","MediaSources":[{"Id":"m","Container":"wma","SupportsDirectPlay":true,"TranscodingUrl":"/audio/t/main.m3u8?x=1"}]}"""
        val stream = runBlocking { emby().stream("t", formats, convert = true) }
        assertTrue(stream.isConverted && stream.url.startsWith("$address/audio/t/main.m3u8"))
        assertTrue(asked.last().body!!.utf8().contains("\"EnableDirectPlay\":false"))
    }
    @Test fun `the words of Jellyfin come with their times or not at all`() {
        answers["/Audio/t/Lyrics"] = """{"Lyrics":[{"Text":" Une lampe ","Start":50000000},{"Text":"sans heure"}]}"""
        assertEquals(listOf(LyricLine(5000, "Une lampe")), runBlocking { emby(ServerKind.JELLYFIN).lyrics("t") })
        assertNull(runBlocking { emby(ServerKind.JELLYFIN).lyrics("autre") })
    }
    @Test fun `a new playlist is made with its songs`() {
        answers["/Playlists"] = "{}"
        runBlocking { emby(ServerKind.JELLYFIN).create("Soir", listOf("a", "b")) }
        assertTrue(asked.last().body!!.utf8().contains("\"Ids\":[\"a\",\"b\"]"))
        runBlocking { emby().create("Soir", listOf("a", "b")) }
        assertEquals("a,b", asked.last().url.queryParameter("Ids"))
    }

    // Plex

    private val route = PlexRoute()
    private val plex get() = PlexServer(Account(address, "m1", "Salon", "u1", "ana", "secret", ServerKind.PLEX), device, OkHttpClient.Builder().addInterceptor(route).build(), route).music
    private fun track(codec: String) = """{"MediaContainer":{"Metadata":[{"ratingKey":"7","type":"track","title":"Départ","grandparentTitle":"Divers","originalTitle":"Nora","parentThumb":"/t","Media":[{"id":4,"audioCodec":"$codec","Part":[{"id":5,"key":"/library/parts/5/1/file.$codec","Stream":[{"id":1,"streamType":2,"codec":"$codec","gain":-7.5},{"id":2,"streamType":4,"codec":"lrc","key":"/library/streams/2"}]}]}]}]}}"""

    @Test fun `Plex gives its file, its loudness and the song's own artist`() {
        answers["/library/metadata/7"] = track("flac"); answers["/identity"] = """{"MediaContainer":{"machineIdentifier":"m1"}}"""
        answers["/library/sections/L/all"] = track("flac")
        val stream = runBlocking { plex.stream("7", formats, convert = false) }
        assertTrue(stream.url.contains("/library/parts/5/1/file.flac"))
        assertFalse("the token is added on the way", stream.url.contains("secret"))
        assertEquals(-7.5, stream.gain!!, 0.0)
        assertEquals("Nora", runBlocking { plex.songs(library, MusicFilter(), 0) }.items.single().artist)
    }
    @Test fun `Plex converts what this device cannot read, and gives the words`() {
        answers["/library/metadata/7"] = track("wmav2"); answers["/identity"] = """{"MediaContainer":{"machineIdentifier":"m1"}}"""
        answers["/library/streams/2"] = """{"MediaContainer":{"Lyrics":[{"Line":[{"startOffset":5000,"Span":[{"text":"Une "},{"text":"lampe"}]},{"startOffset":9000}]}]}}"""
        assertTrue(runBlocking { plex.stream("7", formats, convert = false) }.run { isConverted && url.contains("/music/:/transcode/universal/start.m3u8") })
        assertEquals(listOf(LyricLine(5000, "Une lampe")), runBlocking { plex.lyrics("7") })
    }

    @Test fun `subtitles with no time are not lyrics`() {
        assertEquals(listOf(LyricLine(0, "un"), LyricLine(62_500, "deux trois")), lyricsOf("1\r\n00:00:00,000 --> 00:00:04,000\r\nun\r\n\r\n2\r\n00:01:02,500 --> 00:01:05,000\r\ndeux\r\ntrois\r\n"))
        assertNull(lyricsOf("1\n00:00:00,000 --> 00:00:00,000\nun\n\n2\n00:00:00,000 --> 00:00:00,000\ndeux"))
    }
    @Test fun `a whole list is read page after page`() {
        assertEquals((0..6).toList(), runBlocking { all { start -> Slice((start until minOf(start + 3, 7)).toList(), 7) } })
        assertEquals(6, runBlocking { all(most = 5) { start -> Slice((start until start + 3).toList(), 1000) } }.size)
    }
    @Test fun `a downloaded song keeps its album`() {
        val song = Song("t", "Départ", "Nora", "r", "Brume", "al", 3, 1, 40_000)
        assertEquals(song, song.asTitle().asSong())
    }

    @Test fun aFadeLeavesRoomInAShortSong() {
        assertEquals(5000L, Crossfade.overlapMs(5, 200_000, 180_000))
        assertEquals(4000L, Crossfade.overlapMs(12, 200_000, 8_000))
        assertEquals(0L, Crossfade.overlapMs(5, 200_000, 0))
        assertEquals(0L, Crossfade.overlapMs(0, 200_000, 180_000))
    }

    @Test fun aFadeKeepsTheSameLoudnessAllAlong() {
        assertEquals(1f, Crossfade.volumes(0f).first, 0.001f); assertEquals(0f, Crossfade.volumes(0f).second, 0.001f)
        assertEquals(0f, Crossfade.volumes(2f).first, 0.001f); assertEquals(1f, Crossfade.volumes(2f).second, 0.001f)
        for (i in 0..10) Crossfade.volumes(i / 10f).let { (down, up) -> assertEquals(1f, down * down + up * up, 0.001f) }
    }
}
