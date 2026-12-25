// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.subtitles

import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.await
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.text.Normalizer
import java.util.concurrent.ConcurrentHashMap

@Serializable data class SubtitleLogin(val key: String, val name: String = "", val password: String = "") {
    /** Never in a log by mistake. */
    override fun toString() = "SubtitleLogin"
}

class SubtitleHttp(private val http: OkHttpClient) {
    suspend fun bytes(request: Request): ByteArray = withContext(Dispatchers.IO) {
        // The services ask an app to name itself.
        val named = request.newBuilder().header("User-Agent", "Tribune v${BuildConfig.VERSION_NAME}").build()
        try {
            http.newCall(named).await().use { answer ->
                when (answer.code) {
                    in 200..299 -> Unit
                    401, 403 -> throw SubtitleError.WrongAccount()
                    406 -> throw SubtitleError.DailyLimit()
                    429 -> throw SubtitleError.TooMany()
                    else -> throw SubtitleError.Http(answer.code)
                }
                val out = ByteArrayOutputStream()
                val part = ByteArray(16 * 1024)
                answer.body.byteStream().use { input ->
                    while (true) {
                        val n = input.read(part)
                        if (n < 0) break
                        out.write(part, 0, n)
                        if (out.size() > SubtitleFile.MAX_BYTES) throw SubtitleError.Unreadable()
                    }
                }
                out.toByteArray()
            }
        } catch (_: IOException) { throw SubtitleError.Unreachable() } catch (_: ServerError) { throw SubtitleError.Unreachable() }
    }

    suspend fun json(request: Request): JsonObject {
        val text = String(bytes(request))
        return runCatching { Json.parseToJsonElement(text) as JsonObject }.getOrNull() ?: throw SubtitleError.Http(200)
    }

    companion object {
        /** What is null is left out. */
        fun url(base: String, vararg query: Pair<String, String?>): HttpUrl =
            base.toHttpUrl().newBuilder().apply { for ((name, value) in query) if (value != null) addQueryParameter(name, value) }.build()
    }
}

// A field of the wrong kind is a field that is not there: one odd row must not lose the list.
private fun JsonObject.text(name: String) = (get(name) as? JsonPrimitive)?.contentOrNull?.ifBlank { null }
private fun JsonObject.int(name: String) = text(name)?.toDoubleOrNull()?.toInt()
private fun JsonObject.speed(name: String) = text(name)?.toDoubleOrNull()?.takeIf { it > 0 }
private fun JsonObject.yes(name: String) = (get(name) as? JsonPrimitive)?.booleanOrNull
private fun JsonObject.rows(name: String): List<JsonObject> = (get(name) as? JsonArray).orEmpty().filterIsInstance<JsonObject>()
private fun JsonObject.texts(name: String): List<String> = (get(name) as? JsonArray).orEmpty().mapNotNull { e: JsonElement -> (e as? JsonPrimitive)?.contentOrNull?.ifBlank { null } }

private suspend fun <T> List<String>.each(ask: suspend (String) -> List<T>): List<T> = coroutineScope { map { async { ask(it) } }.awaitAll().flatten() }

/** Episodes only, without an account. */
class SubvaultSource(private val http: SubtitleHttp, private val api: String = "https://api.subvault.tv") : SubtitleSource {
    override val service = SubtitleService.SUBVAULT

    override suspend fun search(query: SubtitleQuery): List<OnlineSubtitle> {
        val episode = query.title.episode ?: return emptyList()
        val show = show(query) ?: return emptyList()
        return query.languages.each { language ->
            find("subtitles", "get", show, "${episode.season}", "${episode.number}", language)?.rows("matchingSubtitles").orEmpty().filter { it.yes("completed") == true }.mapNotNull { row ->
                // One text can name several releases: "WEBRip-ION10, WEB-AFG".
                val releases = (row.text("release") ?: row.text("version")).orEmpty().split(',').map { it.trim() }.filter { it.isNotEmpty() }
                OnlineSubtitle(service, row.text("subtitleId") ?: return@mapNotNull null, language, releases, row.yes("hearingImpaired") == true, downloads = row.int("downloadCount") ?: 0)
            }
        }
    }

    override suspend fun download(subtitle: OnlineSubtitle) = http.bytes(request("subtitles", "download", subtitle.fileId))

    private suspend fun show(query: SubtitleQuery): String? {
        query.title.ids.tvdb?.let { id -> find("shows", "external", "tvdb", "$id")?.rows("shows")?.firstOrNull()?.text("id")?.let { return it } }
        val name = query.title.name.takeIf { it.length >= 3 } ?: return null
        val shows = find("shows", "search", name)?.rows("shows").orEmpty()
        // By name, only the very same will do: the search also lists what merely contains it.
        return (shows.firstOrNull { it.int("tmdbId") != null && it.int("tmdbId") == query.title.ids.tmdb } ?: shows.firstOrNull { plain(it.text("name").orEmpty()) == plain(name) })?.text("id")
    }

    private fun plain(name: String) = Normalizer.normalize(name, Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "").lowercase()

    /** Null when the service does not have it, or is still fetching it. */
    private suspend fun find(vararg path: String): JsonObject? = try { http.json(request(*path)) } catch (e: SubtitleError.Http) { if (e.status == 404 || e.status == 423) null else throw e }

    private fun request(vararg path: String) = Request.Builder().url(api.toHttpUrl().newBuilder().apply { path.forEach(::addPathSegment) }.build()).build()
}

class SubDLSource(
    private val login: SubtitleLogin, private val http: SubtitleHttp,
    private val api: String = "https://api.subdl.com/api/v1", private val files: String = "https://dl.subdl.com",
) : SubtitleSource {
    override val service = SubtitleService.SUBDL

    override suspend fun search(query: SubtitleQuery): List<OnlineSubtitle> {
        val url = SubtitleHttp.url("$api/subtitles", "api_key" to login.key, *parameters(query).toTypedArray())
        // A title it does not know is a 404, or an error with a 200.
        val answer = try { http.json(Request.Builder().url(url).build()) } catch (e: SubtitleError.Http) { if (e.status == 404) return emptyList() else throw e }
        return answer.rows("subtitles").flatMap { subtitles(it, query) }
    }

    override suspend fun download(subtitle: OnlineSubtitle): ByteArray {
        // The id is the path the search gave. It must not lead to another host.
        val url = (files + subtitle.fileId).toHttpUrlOrNull()?.takeIf { subtitle.fileId.startsWith("/") && it.host == files.toHttpUrl().host } ?: throw SubtitleError.Unreadable()
        return http.bytes(Request.Builder().url(url).build())
    }

    override suspend fun check() { http.bytes(Request.Builder().url("$api/me").header("X-API-Key", login.key).build()) }

    private fun parameters(query: SubtitleQuery): List<Pair<String, String?>> {
        val (ids, episode) = query.title.ids to query.title.episode
        val known = ids.imdb != null || ids.tmdb != null
        return listOf(
            "type" to if (episode == null) "movie" else "tv", "imdb_id" to ids.imdb, "tmdb_id" to ids.tmdb?.toString().takeIf { ids.imdb == null },
            "film_name" to query.title.name.takeIf { !known }, "year" to query.title.year?.toString().takeIf { !known },
            "season_number" to episode?.season?.toString(), "episode_number" to episode?.number?.toString(),
            "languages" to query.languages.joinToString(",") { it.uppercase() }, "subs_per_page" to "30", "releases" to "1", "unpack" to "1", "client" to "custom_integration",
        )
    }

    /** The zip's own files when it lists them, else the zip. */
    private fun subtitles(row: JsonObject, query: SubtitleQuery): List<OnlineSubtitle> {
        val episode = query.title.episode
        // When it lacks the episode, it answers with the rest of the show.
        if (episode != null) {
            if ((row.int("season") ?: 0) > 0 && row.int("season") != episode.season) return emptyList()
            if (row.yes("full_season") != true && (row.int("episode") ?: 0) > 0 && row.int("episode") != episode.number) return emptyList()
        }
        val names = listOfNotNull(row.text("release_name")) + row.texts("releases")
        fun made(path: String, from: JsonObject, names: List<String>): OnlineSubtitle? {
            val language = Languages.alpha2(from.text("language") ?: row.text("language") ?: row.text("lang")) ?: return null
            return OnlineSubtitle(service, path, language, names, from.yes("hi") ?: row.yes("hi") ?: false, framesPerSecond = row.speed("fps"))
        }
        val all = row.rows("unpack_files")
        val files = all.filter { episode == null || it.int("episode") == null || it.int("episode") == episode.number && (it.int("season") ?: episode.season) == episode.season }
        // It lists its episodes, and this one is not there.
        if (files.isEmpty() && all.isNotEmpty()) return emptyList()
        // Several are a pack, whose right file is found once it is open.
        files.singleOrNull()?.let { file -> file.text("url")?.let { made(it, file, listOfNotNull(file.text("release_name"), file.text("name")) + names) } }?.let { return listOf(it) }
        return listOfNotNull(row.text("url")?.let { made(it, row, names.ifEmpty { listOfNotNull(row.text("name")) }) })
    }
}

class SubSourceSource(private val login: SubtitleLogin, private val http: SubtitleHttp, private val api: String = "https://api.subsource.net/api/v1") : SubtitleSource {
    override val service = SubtitleService.SUBSOURCE

    override suspend fun search(query: SubtitleQuery): List<OnlineSubtitle> {
        val movie = movie(query) ?: return emptyList()
        return query.languages.each { language ->
            rows("subtitles", "movieId" to movie, "language" to Languages.english(language), "limit" to "100", "sort" to "popular").mapNotNull { row ->
                OnlineSubtitle(
                    service, row.text("subtitleId") ?: return@mapNotNull null, language, row.texts("releaseInfo"), row.yes("hearingImpaired") == true,
                    row.yes("foreignParts") == true, downloads = row.int("downloads") ?: 0, framesPerSecond = row.speed("framerate"),
                )
            }
        }
    }

    override suspend fun download(subtitle: OnlineSubtitle) = http.bytes(request("subtitles/${subtitle.fileId.toLongOrNull() ?: throw SubtitleError.Unreadable()}/download"))
    override suspend fun check() { http.bytes(request("movies/search", "searchType" to "imdb", "imdb" to "tt0133093")) }

    /** Its own id for the film, or for the season: each season is an entry of its own. */
    private suspend fun movie(query: SubtitleQuery): String? {
        val season = query.title.episode?.season
        val imdb = query.title.ids.imdb
        val search = if (imdb != null) arrayOf("searchType" to "imdb", "imdb" to imdb) else arrayOf("searchType" to "text", "q" to query.title.name, "year" to query.title.year?.toString())
        return rows("movies/search", *search, "season" to season?.toString()).firstOrNull { season == null || it.int("season") == season }?.text("movieId")
    }

    private suspend fun rows(path: String, vararg query: Pair<String, String?>): List<JsonObject> =
        try { http.json(request(path, *query)).rows("data") } catch (e: SubtitleError.Http) { if (e.status == 404) emptyList() else throw e }

    private fun request(path: String, vararg query: Pair<String, String?>) = Request.Builder().url(SubtitleHttp.url("$api/$path", *query)).header("X-API-Key", login.key).build()
}

class OpenSubtitlesSource(private val login: SubtitleLogin, private val http: SubtitleHttp, private val api: String = "https://api.opensubtitles.com/api/v1") : SubtitleSource {
    override val service = SubtitleService.OPENSUBTITLES

    override suspend fun search(query: SubtitleQuery): List<OnlineSubtitle> = http.json(request(SubtitleHttp.url("$api/subtitles", *parameters(query).toTypedArray())).build()).rows("data").mapNotNull { row ->
        val about = row["attributes"] as? JsonObject ?: return@mapNotNull null
        // Several files are one film cut in parts, which no longer match the file playing.
        val file = about.rows("files").singleOrNull() ?: return@mapNotNull null
        OnlineSubtitle(
            service, file.text("file_id") ?: return@mapNotNull null, Languages.alpha2(about.text("language")) ?: return@mapNotNull null,
            listOfNotNull(about.text("release"), file.text("file_name")), about.yes("hearing_impaired") == true, about.yes("foreign_parts_only") == true,
            about.yes("ai_translated") == true || about.yes("machine_translated") == true, about.yes("moviehash_match") == true, about.yes("from_trusted") == true,
            about.int("download_count") ?: 0, about.speed("fps"),
        )
    }

    override suspend fun download(subtitle: OnlineSubtitle): ByteArray {
        val file = subtitle.fileId.toLongOrNull() ?: throw SubtitleError.Unreadable()
        val link = try { link(file, signedIn()) } catch (_: SubtitleError.WrongAccount) {
            // A token lasts a day: once more with a new one.
            sessions.remove(login)
            link(file, signedIn())
        }
        val url = link?.toHttpUrlOrNull()?.takeIf { it.isHttps || !api.startsWith("https") } ?: throw SubtitleError.Unreadable()
        return http.bytes(Request.Builder().url(url).build())
    }

    override suspend fun check() { signedIn() }

    private class Session(val token: String, val api: String, val at: Long)

    private suspend fun signedIn(): Session {
        sessions[login]?.takeIf { System.currentTimeMillis() - it.at < TOKEN_MS }?.let { return it }
        val body = buildJsonObject { put("username", login.name); put("password", login.password) }.toString()
        val answer = http.json(request("$api/login".toHttpUrl()).post(body.toRequestBody(JSON)).build())
        // A paid account gets a server of its own.
        val host = answer.text("base_url")?.takeIf { it.endsWith(".opensubtitles.com") && '/' !in it }
        return Session(answer.text("token") ?: throw SubtitleError.WrongAccount(), host?.let { "https://$it/api/v1" } ?: api, System.currentTimeMillis()).also { sessions[login] = it }
    }

    private suspend fun link(file: Long, session: Session): String? = http.json(
        request("${session.api}/download".toHttpUrl()).header("Authorization", "Bearer ${session.token}").post(buildJsonObject { put("file_id", file) }.toString().toRequestBody(JSON)).build(),
    ).text("link")

    private fun request(url: HttpUrl) = Request.Builder().url(url).header("Api-Key", login.key).header("Accept", "*/*")

    companion object {
        private const val TOKEN_MS = 23 * 3_600_000L
        private val JSON = "application/json".toMediaType()
        /** In memory only, and shared: signing in is limited to a few times an hour. */
        private val sessions = ConcurrentHashMap<SubtitleLogin, Session>()

        /** In alphabetical order and lowercase, or the service answers with a redirect. */
        fun parameters(query: SubtitleQuery): List<Pair<String, String>> {
            val values = sortedMapOf("languages" to query.languages.sorted().joinToString(","))
            query.fileHash?.let { values["moviehash"] = it }
            fun put(ids: Ids, before: String): Boolean {
                val imdb = ids.imdb?.removePrefix("tt")?.toLongOrNull()
                if (imdb != null) values["${before}imdb_id"] = "$imdb" else if (ids.tmdb != null) values["${before}tmdb_id"] = "${ids.tmdb}" else return false
                return true
            }
            val episode = query.title.episode
            if (episode != null) {
                if (put(query.title.ids, "parent_") || !put(episode.ids, "")) {
                    if ("parent_imdb_id" !in values && "parent_tmdb_id" !in values) values["query"] = query.title.name.lowercase()
                    values["season_number"] = "${episode.season}"; values["episode_number"] = "${episode.number}"
                }
            } else if (!put(query.title.ids, "")) {
                values["query"] = query.title.name.lowercase()
                query.title.year?.let { values["year"] = "$it" }
            }
            return values.toList()
        }
    }
}
