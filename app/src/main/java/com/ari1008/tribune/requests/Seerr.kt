// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import com.ari1008.tribune.R
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.services.Rating
import com.ari1008.tribune.services.RatingSource
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceJson
import java.util.Locale
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.decodeFromJsonElement
import okhttp3.Cookie
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** Why Seerr said no. */
class SeerrError(val reason: Reason) : ServiceError.Explained(reason.text) {
    enum class Reason(val text: Int) {
        /** Something answered, but not a Seerr that has been set up. */
        NOT_SEERR(R.string.seerr_not_one), WRONG_ACCOUNT(R.string.seerr_wrong_account),
        /** The server has this way of signing in turned off. */
        SIGN_IN_DISABLED(R.string.seerr_disabled),
        /** The saved sign-in has expired or was revoked. */
        SIGNED_OUT(R.string.seerr_signed_out), NOT_ALLOWED(R.string.seerr_not_allowed), QUOTA(R.string.seerr_quota),
        ALREADY(R.string.seerr_already), NOTHING(R.string.seerr_nothing), SERVER(R.string.seerr_failed),
    }
}

/** Where a title or a request stands, as the app shows it. */
enum class Availability { NOT_REQUESTED, WAITING, PROCESSING, PARTIAL, AVAILABLE, DECLINED, FAILED, BLOCKED }

/** A film or series by its TMDB number, which is how Seerr names it. */
@Serializable data class TitleKey(val isFilm: Boolean, val tmdb: Int) { val path get() = "${if (isFilm) "movie" else "tv"}/$tmdb" }

/** Seerr's `MediaStatus`, and one season's. */
@Serializable class SeasonState(val seasonNumber: Int = 0, val status: Int? = null)
@Serializable class StandingRequest(val status: Int? = null, val is4k: Boolean? = null, val seasons: List<SeasonState>? = null) {
    /** Seerr refuses a second request while one is waiting, approved or failed. */
    val isActive get() = is4k != true && (status == 1 || status == 2 || status == 4)
}
@Serializable class MediaInfo(val status: Int? = null, val seasons: List<SeasonState>? = null, val requests: List<StandingRequest>? = null) {
    /** A title removed from the library reads as never requested, unless it was asked for again. */
    val availability get() = when (status) {
        2 -> Availability.WAITING; 3 -> Availability.PROCESSING; 4 -> Availability.PARTIAL; 5 -> Availability.AVAILABLE; 6 -> Availability.BLOCKED
        else -> if (requests.orEmpty().any { it.isActive }) Availability.PROCESSING else Availability.NOT_REQUESTED
    }
    /** Seasons in the library, on their way, or in a request that still stands. */
    val covered: Set<Int> get() =
        (seasons.orEmpty().filter { it.status in 2..6 } + requests.orEmpty().filter { it.isActive }.flatMap { it.seasons.orEmpty() }).mapTo(HashSet()) { it.seasonNumber }
}

@Serializable data class SeerrSeason(val seasonNumber: Int, val name: String? = null, val episodeCount: Int? = null)

/** A title of Seerr's search, lists or title page. One known from elsewhere has only its name until Seerr answers. */
data class SeerrTitle(
    val key: TitleKey, val name: String, val year: String? = null, val overview: String? = null, val poster: Picture? = null, val backdrop: Picture? = null,
    /** On a title page only. */
    val minutes: Int? = null, val genres: List<String> = emptyList(), val seasons: List<SeerrSeason> = emptyList(), val media: MediaInfo? = null,
) {
    val availability get() = media?.availability ?: Availability.NOT_REQUESTED
    /** The seasons a request can still ask for. Specials stay out, as in Seerr's own "all". */
    val requestable: List<SeerrSeason> get() = media?.covered.orEmpty().let { covered -> seasons.filter { it.seasonNumber > 0 && it.seasonNumber !in covered } }
    val canRequest get() = if (key.isFilm) availability == Availability.NOT_REQUESTED else availability != Availability.BLOCKED && requestable.isNotEmpty()
}

/** One request. It names its title by number only. */
@Serializable
class SeerrRequest(val id: Int, val status: Int = 0, private val type: String = "movie", private val media: Media = Media(), private val seasons: List<SeasonState>? = null, val requestedBy: SeerrUser? = null) {
    @Serializable class Media(val tmdbId: Int = 0, val status: Int? = null)
    val key get() = TitleKey(type != "tv", media.tmdbId)
    val seasonNumbers: List<Int> get() = seasons.orEmpty().map { it.seasonNumber }.sorted()
    /** The request's own answer first, then how far its title has come. */
    val availability get() = when (status) {
        1 -> Availability.WAITING; 3 -> Availability.DECLINED; 4 -> Availability.FAILED; 5 -> Availability.AVAILABLE
        else -> when (media.status) { 5 -> Availability.AVAILABLE; 4 -> Availability.PARTIAL; else -> Availability.PROCESSING }
    }
    /** Only an unanswered request can be taken back by the person who made it. */
    val canCancel get() = status == 1
}

@Serializable class SeerrUser(val id: Int, val displayName: String? = null, private val permissions: Int = 0) {
    /** Seerr's own bits: administrator, or allowed to manage requests. */
    val canManageRequests get() = permissions and (2 or 16) != 0
}

/** The sign-in every call carries: Seerr's session cookie, or the server's key, which acts as its owner. */
@Serializable data class SeerrCredential(val value: String, val isKey: Boolean)

/** One Seerr server. [language] is that of the titles and summaries. */
class SeerrClient(val address: String, private val credential: SeerrCredential?, private val http: ServiceHttp, private val language: String = Locale.getDefault().language) : RatingSource {
    /** The curated lists, in page order. */
    enum class Shelf(val path: String, val title: Int) {
        TRENDING("discover/trending", R.string.seerr_trending), FILMS("discover/movies", R.string.seerr_films), SERIES("discover/tv", R.string.seerr_series),
        UPCOMING_FILMS("discover/movies/upcoming", R.string.seerr_upcoming_films), UPCOMING_SERIES("discover/tv/upcoming", R.string.seerr_upcoming_series),
    }

    /** The server's name, and the address that answered: a redirection to HTTPS would turn a later POST into a GET. */
    suspend fun info(): Pair<String, String> {
        val path = "settings/public"
        val answer = raw("GET", path)
        val info = runCatching { answer.takeIf { it.status == 200 }?.read<Info>() }.getOrNull()
        if (info?.initialized != true) throw SeerrError(SeerrError.Reason.NOT_SEERR)
        return (info.applicationTitle?.ifBlank { null } ?: "Seerr") to (answer.url.toString().removeSuffix("/api/v1/$path").takeIf { it != answer.url.toString() } ?: address)
    }
    /** With the media server's account (Emby or Jellyfin), as on Seerr's own page. */
    suspend fun signIn(name: String, password: String) = signIn("auth/jellyfin", mapOf("username" to name, "password" to password))
    /** With an account made in Seerr. */
    suspend fun signInWithEmail(email: String, password: String) = signIn("auth/local", mapOf("email" to email, "password" to password))
    private suspend fun signIn(path: String, body: Map<String, String>): Pair<SeerrUser, SeerrCredential> {
        val answer = raw("POST", path, body = ServiceJson.encodeToString(body))
        if (answer.status != 200) {
            val words = message(answer)
            throw SeerrError(when {
                words.contains("disabled", true) -> SeerrError.Reason.SIGN_IN_DISABLED
                answer.status == 401 || answer.status == 403 || words == "INVALID_CREDENTIALS" -> SeerrError.Reason.WRONG_ACCOUNT
                else -> SeerrError.Reason.SERVER
            })
        }
        val session = Cookie.parseAll(answer.url, answer.headers).firstOrNull { it.name == COOKIE }?.value ?: throw SeerrError(SeerrError.Reason.SERVER)
        return answer.read<SeerrUser>() to SeerrCredential(session, isKey = false)
    }
    suspend fun me(): SeerrUser = get("auth/me")
    suspend fun signOut() { raw("POST", "auth/logout") }

    suspend fun search(text: String): List<SeerrTitle> = page("search", "query" to text)
    suspend fun shelf(shelf: Shelf): List<SeerrTitle> = page(shelf.path)
    suspend fun title(key: TitleKey): SeerrTitle = get<Row>(key.path, "language" to language).title(key.isFilm)

    /** Rotten Tomatoes, and for a film IMDb, as Seerr's own title page shows them. */
    override suspend fun ratings(isFilm: Boolean, ids: Ids): List<Rating> {
        val key = TitleKey(isFilm, ids.tmdb ?: return emptyList())
        val both = if (isFilm) get<Scores>("${key.path}/ratingscombined") else Scores(rt = get("${key.path}/ratings"))
        return Rating.ordered(listOf(Rating.of("tomatoes", both.rt?.criticsScore), Rating.of("popcorn", both.rt?.audienceScore), Rating.of("imdb", both.imdb?.criticsScore)))
    }

    /** Newest first, and one person's: an administrator would otherwise see everyone's. */
    suspend fun requests(user: Int): List<SeerrRequest> =
        get<Requests>("request", "take" to "40", "skip" to "0", "sort" to "added", "filter" to "all", "requestedBy" to "$user").results

    /** Everyone's that wait for an answer, the oldest first. */
    suspend fun pending(): List<SeerrRequest> = get<Requests>("request", "take" to "40", "skip" to "0", "sort" to "added", "filter" to "pending").results.reversed()
    suspend fun answer(request: Int, accept: Boolean) { val answer = raw("POST", "request/$request/${if (accept) "approve" else "decline"}"); if (answer.status !in 200..299) throw failure(answer) }

    /** Asks for a film, or for these seasons of a series. */
    suspend fun request(key: TitleKey, seasons: List<Int> = emptyList()) {
        val answer = raw("POST", "request", body = ServiceJson.encodeToString(Wanted(if (key.isFilm) "movie" else "tv", key.tmdb, seasons.takeIf { !key.isFilm })))
        when {
            answer.status == 201 -> return
            // Every season asked for is already on its way.
            answer.status == 202 -> throw SeerrError(SeerrError.Reason.NOTHING)
            answer.status == 409 -> throw SeerrError(SeerrError.Reason.ALREADY)
            answer.status == 403 && message(answer).contains("quota", true) -> throw SeerrError(SeerrError.Reason.QUOTA)
            else -> throw failure(answer)
        }
    }
    suspend fun cancel(request: Int) { val answer = raw("DELETE", "request/$request"); if (answer.status != 204) throw failure(answer) }

    private suspend fun page(path: String, vararg query: Pair<String, String>): List<SeerrTitle> =
        // People and collections, which a search also returns, are left out, and so is an entry that can't be read.
        get<Page>(path, *query, "page" to "1", "language" to language).results.mapNotNull { row ->
            runCatching { ServiceJson.decodeFromJsonElement<Row>(row) }.getOrNull()?.let { when (it.mediaType) { "movie" -> it.title(true); "tv" -> it.title(false); else -> null } }
        }.distinctBy { it.key }

    private suspend inline fun <reified T> get(path: String, vararg query: Pair<String, String>): T {
        val answer = raw("GET", path, *query)
        if (answer.status != 200) throw failure(answer)
        return answer.read()
    }
    /** Seerr answers 403 both to a stranger and to a person without the permission; asking who is signed in tells them apart. */
    private suspend fun failure(answer: ServiceHttp.Answer) = SeerrError(when (answer.status) {
        401 -> SeerrError.Reason.SIGNED_OUT
        403 -> if (runCatching { raw("GET", "auth/me").status }.getOrDefault(200) in listOf(401, 403)) SeerrError.Reason.SIGNED_OUT else SeerrError.Reason.NOT_ALLOWED
        else -> SeerrError.Reason.SERVER
    })
    private suspend fun raw(method: String, path: String, vararg query: Pair<String, String>, body: String? = null): ServiceHttp.Answer = http.ask(
        Request.Builder().url(ServiceHttp.url("$address/api/v1/$path", *query)).header("Accept", "application/json").apply {
            if (credential != null) { if (credential.isKey) header("X-Api-Key", credential.value) else header("Cookie", "$COOKIE=${credential.value}") }
        }.method(method, if (method == "POST") (body ?: "{}").toRequestBody("application/json".toMediaType()) else null).build(),
    )
    private fun message(answer: ServiceHttp.Answer): String = runCatching { answer.read<Failure>() }.getOrNull()?.let { it.message ?: it.error }.orEmpty()

    @Serializable private class Info(val initialized: Boolean = false, val applicationTitle: String? = null)
    @Serializable private class Failure(val message: String? = null, val error: String? = null)
    @Serializable private class Page(val results: List<JsonElement> = emptyList())
    @Serializable private class Requests(val results: List<SeerrRequest> = emptyList())
    @Serializable private class Wanted(val mediaType: String, val mediaId: Int, val seasons: List<Int>? = null)
    @Serializable private class Scores(val rt: Score? = null, val imdb: Score? = null)
    @Serializable private class Score(val criticsScore: Double? = null, val audienceScore: Double? = null)
    @Serializable private class Genre(val name: String = "")
    @Serializable private class Row(
        val id: Int, val mediaType: String? = null, val title: String? = null, val name: String? = null, val overview: String? = null, val posterPath: String? = null, val backdropPath: String? = null,
        val releaseDate: String? = null, val firstAirDate: String? = null, val runtime: Int? = null, val genres: List<Genre>? = null, val seasons: List<SeerrSeason>? = null, val mediaInfo: MediaInfo? = null,
    ) {
        fun title(isFilm: Boolean) = SeerrTitle(
            TitleKey(isFilm, id), (if (isFilm) title else name).orEmpty(), (if (isFilm) releaseDate else firstAirDate)?.take(4)?.ifEmpty { null }, overview?.ifBlank { null },
            posterPath?.let { Picture("https://image.tmdb.org/t/p/w500$it") }, backdropPath?.let { Picture("https://image.tmdb.org/t/p/w1280$it") },
            runtime?.takeIf { it > 0 }, genres.orEmpty().map { it.name }.filter { it.isNotEmpty() }, seasons.orEmpty(), mediaInfo,
        )
    }

    companion object {
        private const val COOKIE = "connect.sid"
        /** What was typed, with or without `http://`; null for what can't be an address. */
        fun address(typed: String): String? = typed.trim().let { if ("://" in it) it else "http://$it" }.toHttpUrlOrNull()
            ?.newBuilder()?.query(null)?.fragment(null)?.build()?.toString()?.trimEnd('/')?.removeSuffix("/login")
    }
}
