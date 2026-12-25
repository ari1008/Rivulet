package com.ari1008.tribune

import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.subtitles.AddedSubtitles
import com.ari1008.tribune.subtitles.Languages
import com.ari1008.tribune.subtitles.MovieHash
import com.ari1008.tribune.subtitles.OnlineSubtitle
import com.ari1008.tribune.subtitles.OpenSubtitlesSource
import com.ari1008.tribune.subtitles.RankedSubtitle.Match
import com.ari1008.tribune.subtitles.ReleaseName
import com.ari1008.tribune.subtitles.SubDLSource
import com.ari1008.tribune.subtitles.SubSourceSource
import com.ari1008.tribune.subtitles.SubtitleError
import com.ari1008.tribune.subtitles.SubtitleFile
import com.ari1008.tribune.subtitles.SubtitleHttp
import com.ari1008.tribune.subtitles.SubtitleLogin
import com.ari1008.tribune.subtitles.SubtitleQuery
import com.ari1008.tribune.subtitles.SubtitleRanking
import com.ari1008.tribune.subtitles.SubtitleService
import com.ari1008.tribune.subtitles.SubvaultSource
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
import java.io.ByteArrayOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class SubtitlesTest {
    private val web = MockWebServer()
    private val http = SubtitleHttp(OkHttpClient())
    private val asked = java.util.Collections.synchronizedList(mutableListOf<RecordedRequest>())
    private val answers = java.util.concurrent.ConcurrentHashMap<String, Pair<Int, String>>()
    private val api get() = web.url("/api").toString()

    @Before fun start() {
        web.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                asked += request
                val (code, body) = answers[request.url.encodedPath] ?: (404 to "")
                return MockResponse(code = code, body = body)
            }
        }
        web.start()
    }

    @After fun stop() = web.close()

    private val film = SubtitleQuery(Identity("Dune", 2021, Ids("tt1160419", 438631), fileName = "Dune.2021.1080p.BluRay.x264-SPARKS.mkv", framesPerSecond = 23.976), null, listOf("fr", "en"))
    private val episode = SubtitleQuery(Identity("Dark", 2017, Ids("tt5753856", 70523, 334824), Identity.Episode(1, 2), "Dark.S01E02.720p.WEB-DL.x264-NTb.mkv"), null, listOf("fr"))
    private fun found(id: String, release: String, language: String = "fr", service: SubtitleService = SubtitleService.SUBDL) = OnlineSubtitle(service, id, language, listOf(release))
    private val srt = "1\n00:00:01,000 --> 00:00:02,000\nÇa va\n"
    private fun zip(vararg files: Pair<String, String>) = ByteArrayOutputStream().also { out -> ZipOutputStream(out).use { z -> files.forEach { (n, t) -> z.putNextEntry(ZipEntry(n)); z.write(t.toByteArray()) } } }.toByteArray()
    private inline fun <reified E : Throwable> refuses(crossinline what: suspend () -> Unit) {
        val error = runCatching { runBlocking { what() } }.exceptionOrNull()
        assertTrue("got $error", error is E)
    }

    // Names

    @Test fun aNameSaysItsRelease() {
        val name = ReleaseName("Dune.2021.EXTENDED.1080p.AMZN.WEB-DL.x264-GROUP.mkv")
        assertEquals(ReleaseName.Origin.WEB, name.origin); assertEquals("amzn", name.service); assertEquals("group", name.group); assertEquals(setOf("extended"), name.cuts)
        assertEquals(setOf(ReleaseName.Episode(1, 2), ReleaseName.Episode(1, 3)), ReleaseName.episodes("Dark.S01E02E03.720p"))
        assertEquals(setOf(ReleaseName.Episode(1, 2)), ReleaseName.episodes("Dark 1x02"))
        assertTrue(ReleaseName.episodes("Film.1920x1080.mkv").isEmpty())
        assertNull(ReleaseName("Dune 2021 WEB-DL").group)
    }

    @Test fun languagesAreReadHoweverTheyAreWritten() {
        for (name in listOf("FR", "fra", "fre", "French", "fr-CA")) assertEquals("fr", Languages.alpha2(name))
        assertEquals("he", Languages.alpha2("he")); assertEquals("pt", Languages.alpha2("pt-br")); assertNull(Languages.alpha2(""))
        assertEquals("fr", Languages.inFileName("Movie.fr.forced.srt")); assertEquals("fr", Languages.inFileName("Movie.French.srt")); assertNull(Languages.inFileName("Movie.srt"))
    }

    // Order

    @Test fun theLikeliestInSyncComesFirst() {
        val list = SubtitleRanking.rank(listOf(
            found("cam", "Dune.2021.HDCAM.x264-NOPE"), found("web", "Dune.2021.1080p.WEB-DL.x264-NTb"), found("english", "Dune.2021.1080p.BluRay.x264-SPARKS", "en"),
            found("cut", "Dune.2021.EXTENDED.1080p.BluRay.x264-SPARKS"), found("same", "Dune.2021.1080p.BluRay.x264-SPARKS"), found("disc", "Dune.2021.720p.BluRay.x264-YIFY"),
            found("hash", "Anything").copy(matchesHash = true),
        ), film)
        assertEquals(listOf("hash", "same", "disc", "web", "cam", "cut", "english"), list.map { it.subtitle.fileId })
        assertEquals(listOf(Match.EXACT, Match.SAME_RELEASE, Match.SAME_ORIGIN, Match.OTHER_RELEASE), list.take(4).map { it.match })
    }

    @Test fun anotherEpisodeIsDroppedAndCopiesAreOneRow() {
        val list = SubtitleRanking.rank(listOf(
            found("other", "Dark.S01E03.720p.WEB-DL.x264-NTb"), found("b", "Dark.S01E02.720p.WEB-DL.x264-NTb", service = SubtitleService.SUBSOURCE),
            found("a", "Dark S01E02 720p WEB-DL x264-NTb", service = SubtitleService.SUBVAULT), found("c", "Dark.S01E02.720p.WEB-DL.x264-NTb", service = SubtitleService.SUBSOURCE),
        ), episode)
        assertEquals(2, list.size)
        assertEquals(listOf(SubtitleService.SUBVAULT, SubtitleService.SUBSOURCE), list[0].services)
    }

    @Test fun aForcedOneIsNeverPickedAlone() {
        val list = SubtitleRanking.rank(listOf(found("forced", "Dune.2021.1080p.BluRay.x264-SPARKS").copy(isForced = true), found("full", "Dune.WEB")), film)
        assertEquals("full", SubtitleRanking.best(list, "fr", emptySet())?.subtitle?.fileId)
        assertNull(SubtitleRanking.best(list, "fr", setOf(list[0].id)))
    }

    // Files

    @Test fun theRightEpisodeIsTakenFromAPack() {
        val pack = zip("Dark.S01E01.srt" to srt.replace("Ça", "Un"), "__MACOSX/._Dark.S01E02.srt" to "x", "sub/Dark.S01E02.srt" to srt, "read.me" to "x")
        val file = SubtitleFile.read(listOf(SubtitleFile.Raw("", pack)), "fr", episode)
        assertEquals("Dark.S01E02.srt", file.name); assertEquals(srt, file.text)
        refuses<SubtitleError.Unreadable> { SubtitleFile.read(listOf(SubtitleFile.Raw("", zip("Dark.S01E05.srt" to srt))), "fr", episode) }
    }

    @Test fun oldEncodingsKeepTheirAccents() {
        fun read(text: String, charset: String, language: String?) = SubtitleFile.read(listOf(SubtitleFile.Raw("a.srt", text.toByteArray(charset(charset)))), language, null).text
        assertEquals(srt, read(srt, "windows-1252", "fr"))
        assertEquals(srt.replace("Ça va", "Привет"), read(srt.replace("Ça va", "Привет"), "windows-1251", "ru"))
        assertEquals(srt.replace("Ça va", "zażółć"), read(srt.replace("Ça va", "zażółć"), "windows-1250", "pl"))
        assertEquals(srt, read(srt, "UTF-16", null))
    }

    @Test fun whatIsNotASubtitleIsRefused() {
        refuses<SubtitleError.Unreadable> { SubtitleFile.read(listOf(SubtitleFile.Raw("a.srt", "<html>Sign in</html>".toByteArray())), "fr", null) }
        assertEquals(SubtitleFile.Format.VTT, SubtitleFile.read(listOf(SubtitleFile.Raw("a.txt", "WEBVTT\n\n00:01.000 --> 00:02.000\nx".toByteArray())), null, null).format)
        assertEquals(SubtitleFile.Format.ASS, SubtitleFile.read(listOf(SubtitleFile.Raw("a.txt", "[Script Info]\n[Events]\n".toByteArray())), null, null).format)
    }

    @Test fun theFingerprintIsOpenSubtitlesOne() {
        assertEquals("0000000000020000", MovieHash.of(131_072, ByteArray(65_536), ByteArray(65_536)))
        val ones = ByteArray(65_536).also { it[0] = 1 }
        assertEquals("0000000000020002", MovieHash.of(131_072, ones, ones))
        assertNull(MovieHash.of(1000, ByteArray(65_536), ByteArray(65_536)))
    }

    @Test fun whatIsAddedIsFoundAgain() {
        val folder = java.nio.file.Files.createTempDirectory("subs").toFile()
        try {
            val file = SubtitleFile("a", SubtitleFile.Format.SRT, srt)
            val first = AddedSubtitles(folder).add("s|1", file, "A", "fr", "SUBDL:1")
            AddedSubtitles(folder).delay("s|1", first.id, 300)
            val again = AddedSubtitles(folder)
            assertEquals(first.id, again.of("s|1").selected); assertEquals(300L, again.of("s|1").delays[first.id])
            assertEquals(first.id, again.add("s|1", file, "A", "fr", "SUBDL:1").id); assertEquals(1, again.of("s|1").files.size)
            again.remove("s|1", first.id)
            assertTrue(folder.listFiles()!!.isEmpty()); assertTrue(again.of("s|1").files.isEmpty())
        } finally { folder.deleteRecursively() }
    }

    // Services

    @Test fun subvaultHasSeriesAlone() = runBlocking {
        answers["/api/shows/external/tvdb/334824"] = 200 to """{"shows":[{"id":"sh","name":"Dark"}]}"""
        answers["/api/subtitles/get/sh/1/2/fr"] = 200 to """{"matchingSubtitles":[{"subtitleId":"a","version":"WEB-NTb, WEBRip-ION10","completed":true,"hearingImpaired":false,"downloadCount":5},{"subtitleId":"b","version":"x","completed":false},7]}"""
        val source = SubvaultSource(http, api)
        assertEquals(listOf(listOf("WEB-NTb", "WEBRip-ION10")), source.search(episode).map { it.releases })
        answers["/api/subtitles/get/sh/1/2/fr"] = 423 to ""
        assertTrue(source.search(episode).isEmpty())
        val before = asked.size
        assertTrue(source.search(film).isEmpty()); assertEquals(before, asked.size)
    }

    @Test fun subdlTakesTheEpisodesOwnFile() = runBlocking {
        answers["/api/subtitles"] = 200 to """{"status":true,"subtitles":[
            {"release_name":"Dark.S01","language":"FR","url":"/pack.zip","full_season":true,"season":1,"fps":"25","unpack_files":[{"name":"e1","season":1,"episode":1,"url":"/1"},{"name":"e2","season":1,"episode":2,"url":"/2"}]},
            {"release_name":"Dark.S01E04","language":"FR","url":"/4.zip","season":1,"episode":4},{"release_name":"no language","url":"/x"}]}"""
        val source = SubDLSource(SubtitleLogin("k"), http, api, web.url("/").toString().trimEnd('/'))
        val one = source.search(episode).single()
        assertEquals("/2", one.fileId); assertEquals(25.0, one.framesPerSecond!!, 0.0)
        assertEquals("tt5753856", asked.last().url.queryParameter("imdb_id")); assertNull(asked.last().url.queryParameter("film_name"))
        refuses<SubtitleError.Unreadable> { source.download(one.copy(fileId = "@evil.test/x")) }
    }

    @Test fun subsourceIsAskedBySeason() = runBlocking {
        answers["/api/movies/search"] = 200 to """{"data":[{"movieId":1,"season":2},{"movieId":9,"season":1}]}"""
        answers["/api/subtitles"] = 200 to """{"data":[{"subtitleId":3,"releaseInfo":["Dark.S01E02"],"downloads":8}]}"""
        assertEquals("3", SubSourceSource(SubtitleLogin("k"), http, api).search(episode).single().fileId)
        assertEquals("9", asked.last().url.queryParameter("movieId")); assertEquals("french", asked.last().url.queryParameter("language")); assertEquals("k", asked.last().headers["X-API-Key"])
    }

    @Test fun openSubtitlesIsAskedInItsOwnOrder() {
        assertEquals(listOf("imdb_id" to "1160419", "languages" to "en,fr", "moviehash" to "ab"), OpenSubtitlesSource.parameters(film.copy(fileHash = "ab")))
        assertEquals(listOf("episode_number" to "2", "languages" to "fr", "parent_imdb_id" to "5753856", "season_number" to "1"), OpenSubtitlesSource.parameters(episode))
        val nameless = episode.copy(title = episode.title.copy(ids = Ids.NONE, episode = Identity.Episode(1, 2, Ids("tt0000042"))))
        assertEquals(listOf("imdb_id" to "42", "languages" to "fr"), OpenSubtitlesSource.parameters(nameless))
        assertEquals(listOf("languages" to "en,fr", "query" to "dune", "year" to "2021"), OpenSubtitlesSource.parameters(film.copy(title = film.title.copy(ids = Ids.NONE))))
    }

    @Test fun anOldTokenIsRenewedOnce() = runBlocking {
        val login = SubtitleLogin("k", "me", "secret-${System.nanoTime()}")
        val source = OpenSubtitlesSource(login, http, api)
        answers["/api/login"] = 200 to """{"token":"t","base_url":"evil.test"}"""
        answers["/api/download"] = 401 to ""
        refuses<SubtitleError.WrongAccount> { source.download(found("5", "x", service = SubtitleService.OPENSUBTITLES)) }
        assertEquals(listOf("/api/login", "/api/download", "/api/login", "/api/download"), asked.map { it.url.encodedPath })
        answers["/api/download"] = 200 to """{"link":"${web.url("/file")}"}"""
        answers["/file"] = 200 to srt
        assertEquals(srt, String(source.download(found("5", "x"))))
        // The key is the service's own, not its storage's.
        assertNull(asked.last().headers["Api-Key"]); assertNull(asked.last().headers["Authorization"])
        assertFalse(login.toString().contains("secret"))
    }

    @Test fun refusalsAreNamed() {
        val source = SubSourceSource(SubtitleLogin("k"), http, api)
        for ((code, kind) in listOf(401 to SubtitleError.WrongAccount::class, 406 to SubtitleError.DailyLimit::class, 429 to SubtitleError.TooMany::class, 500 to SubtitleError.Http::class)) {
            answers["/api/movies/search"] = code to "key=k"
            val error = runCatching { runBlocking { source.search(film) } }.exceptionOrNull()!!
            assertEquals(kind, error::class); assertNull(error.message)
        }
    }

    @Test fun emptyIdsAreNoIds() {
        assertEquals(Ids("tt1", 5, null), Ids.of(mapOf("IMDB" to "tt1", "Tmdb" to "5", "Tvdb" to "")))
        assertTrue(Ids.of(null).isEmpty)
    }
}
