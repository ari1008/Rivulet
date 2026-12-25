// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.tracking

import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.R
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceJson
import com.ari1008.tribune.services.SnakeJson
import java.time.Instant
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.add
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import okhttp3.FormBody
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody

/** A film or series as the services know it. With [episode], the name, the year and the numbers are still the series'. */
@Serializable
data class Tracked(val isFilm: Boolean, val name: String, val year: Int? = null, val ids: Ids = Ids.NONE, val episode: Identity.Episode? = null) {
    /** The film or the series itself, which is what stars and a like are about. */
    val whole get() = if (episode == null) this else copy(episode = null)
    /** The same from any page: its best number, else its name. */
    val key get() = (if (isFilm) "movie:" else "show:") + (ids.tmdb?.let { "tmdb:$it" } ?: ids.imdb?.let { "imdb:$it" } ?: ids.tvdb?.let { "tvdb:$it" } ?: name.lowercase())

    companion object {
        fun of(known: Identity, isFilm: Boolean) = Tracked(isFilm, known.name, known.year, known.ids, known.episode)
    }
}

/** The services that keep a history the app can write to. */
@Serializable
enum class TrackingService(val title: String, /** Where a person makes the app whose client ID is used here. */ val register: String, /** Simkl has no like, only stars. */ val hasLikes: Boolean) {
    TRAKT("Trakt", "https://developer.trakt.tv/apps", true), SIMKL("Simkl", "https://simkl.com/settings/developer/", false),
}

class TrackingError(val reason: Reason, val status: Int = 0, code: String = "") : ServiceError.Explained(reason.text, if (reason == Reason.REFUSED) listOf(code, status) else listOf(status)) {
    enum class Reason(val text: Int) {
        WRONG_ID(R.string.tracking_wrong_id),
        /** Simkl's first kind of app, which can't sign in this way. */
        OLD_ID(R.string.tracking_old_id),
        /** The app was made for a server, which has to send a secret this one never asks for. */
        NEEDS_SECRET(R.string.tracking_needs_secret),
        REFUSED(R.string.tracking_refused), CODE_EXPIRED(R.string.tracking_code_expired), DENIED(R.string.tracking_denied), SIGNED_OUT(R.string.tracking_signed_out),
        /** Sending it again changes nothing. */
        UNKNOWN_TITLE(R.string.tracking_unknown_title), SERVER(R.string.service_http),
    }
    /** The same request may go through next time. */
    val isTemporary get() = reason == Reason.SIGNED_OUT || reason == Reason.SERVER && (status == 429 || status >= 500)
}

@Serializable data class TrackingTokens(val access: String, val refresh: String, val expires: Long) {
    /** A day early, so that a film started now does not outlive its token. */
    fun needsRefresh(now: Long) = now > expires - 86_400_000
}
/** What a person types, or opens, on the service's site. */
data class DeviceCode(val device: String, val typed: String, val page: String, val expires: Long, val intervalMs: Long)

/** What happened, with how far in percent. A stop at 80 or more counts as watched on both services. */
@Serializable
sealed interface TrackingEvent {
    @Serializable data class Started(val percent: Double) : TrackingEvent
    @Serializable data class Paused(val percent: Double) : TrackingEvent
    @Serializable data class Stopped(val percent: Double) : TrackingEvent
    @Serializable data class Watched(val at: Long) : TrackingEvent
    /** 1 to 10. */
    @Serializable data class Rated(val score: Int) : TrackingEvent
    @Serializable data object Unrated : TrackingEvent
    @Serializable data class Liked(val liked: Boolean) : TrackingEvent
}

/** One service, with the person's own client ID. Holds no account: [TrackingHub] does. */
class TrackingClient(val service: TrackingService, typedId: String, private val http: ServiceHttp, private val now: () -> Long = System::currentTimeMillis, /** For the tests. */ private val base: String? = null) {
    val clientId = cleaned(typedId)
    private val isTrakt = service == TrackingService.TRAKT

    // Signing in

    suspend fun deviceCode(): DeviceCode {
        val answer = http.ask(auth(if (isTrakt) "/oauth/device/code" else "/oauth2/device", "client_id" to clientId, "scope" to "media:read media:write".takeIf { !isTrakt }))
        if (answer.status != 200) throw refusal(answer)
        val code = runCatching { answer.read<CodeReply>(SnakeJson) }.getOrNull()
        val page = listOfNotNull(code?.verificationUriComplete, code?.verificationUrl, code?.verificationUri).firstOrNull { it.startsWith("https://") }
        if (code == null || page == null) throw TrackingError(TrackingError.Reason.SERVER, answer.status)
        return DeviceCode(code.deviceCode, code.userCode, page, now() + (code.expiresIn * 1000).toLong(), ((code.interval ?: 5.0).coerceAtLeast(1.0) * 1000).toLong())
    }

    /** Waits for the person to approve, and asks no faster than the service allows. */
    suspend fun tokens(code: DeviceCode, wait: suspend (Long) -> Unit = { delay(it) }): TrackingTokens {
        var every = code.intervalMs
        while (now() < code.expires) {
            wait(every)
            // Approving happens in another app, which can cut this one's connection for a moment.
            val answer = try { http.ask(poll(code)) } catch (_: ServiceError.Unreachable) { continue }
            if (answer.status == 200) return read(answer)
            if (isTrakt) when (answer.status) {
                400 -> Unit
                429 -> every += 5_000
                418 -> throw TrackingError(TrackingError.Reason.DENIED)
                404, 409, 410 -> throw TrackingError(TrackingError.Reason.CODE_EXPIRED)
                else -> if (answer.status < 500) throw refusal(answer)
            } else when (failure(answer)?.error) {
                "authorization_pending" -> Unit
                "slow_down" -> every += 5_000
                "access_denied" -> throw TrackingError(TrackingError.Reason.DENIED)
                "expired_token" -> throw TrackingError(TrackingError.Reason.CODE_EXPIRED)
                // The same client ID was good enough for the code, so only the secret is missing.
                "invalid_client" -> throw TrackingError(TrackingError.Reason.NEEDS_SECRET)
                else -> if (answer.status < 500) throw refusal(answer)
            }
        }
        throw TrackingError(TrackingError.Reason.CODE_EXPIRED)
    }
    private fun poll(code: DeviceCode) = if (isTrakt) auth("/oauth/device/token", "code" to code.device, "client_id" to clientId)
        else auth("/oauth2/token", "grant_type" to "urn:ietf:params:oauth:grant-type:device_code", "client_id" to clientId, "device_code" to code.device)

    suspend fun refresh(tokens: TrackingTokens): TrackingTokens {
        val answer = http.ask(auth(if (isTrakt) "/oauth/token" else "/oauth2/token", "grant_type" to "refresh_token", "refresh_token" to tokens.refresh, "client_id" to clientId, "redirect_uri" to "urn:ietf:wg:oauth:2.0:oob".takeIf { isTrakt }))
        return when (answer.status) {
            200 -> read(answer)
            400, 401, 403 -> throw TrackingError(TrackingError.Reason.SIGNED_OUT)
            else -> throw TrackingError(TrackingError.Reason.SERVER, answer.status)
        }
    }
    suspend fun revoke(tokens: TrackingTokens) { http.ask(auth(if (isTrakt) "/oauth/revoke" else "/oauth2/revoke", "token" to tokens.access, "client_id" to clientId)) }

    private fun read(answer: ServiceHttp.Answer): TrackingTokens = answer.read<TokenReply>(SnakeJson).let { TrackingTokens(it.accessToken, it.refreshToken, now() + (it.expiresIn * 1000).toLong()) }
    private fun failure(answer: ServiceHttp.Answer) = runCatching { answer.read<Failure>(SnakeJson) }.getOrNull()
    /** Only the service's code is passed on: its longer text could repeat the client ID. */
    private fun refusal(answer: ServiceHttp.Answer): TrackingError {
        val failure = if (answer.status < 500) failure(answer) else null
        return when {
            failure == null -> TrackingError(TrackingError.Reason.SERVER, answer.status)
            failure.error != "invalid_client" -> TrackingError(TrackingError.Reason.REFUSED, answer.status, failure.error.take(60))
            // Simkl gives both cases the same code, and tells them apart in the text alone.
            failure.errorDescription.orEmpty().contains("not enabled for OAuth 2.0") -> TrackingError(TrackingError.Reason.OLD_ID)
            else -> TrackingError(TrackingError.Reason.WRONG_ID)
        }
    }

    // What the person did

    suspend fun send(event: TrackingEvent, title: Tracked, token: String) {
        val answer = http.ask(request(event, title, token) ?: return)
        when (answer.status) {
            // Both answer 2xx for a title they could not match, and list it.
            in 200..299 -> if (isUnknown(answer)) throw TrackingError(TrackingError.Reason.UNKNOWN_TITLE)
            // Trakt: scrobbled a moment ago, or stopped under 1%.
            409, 422 -> Unit
            401 -> throw TrackingError(TrackingError.Reason.SIGNED_OUT)
            404 -> throw TrackingError(TrackingError.Reason.UNKNOWN_TITLE)
            else -> throw TrackingError(TrackingError.Reason.SERVER, answer.status)
        }
    }
    private fun isUnknown(answer: ServiceHttp.Answer): Boolean =
        ((runCatching { answer.read<JsonElement>() }.getOrNull() as? JsonObject)?.get("not_found") as? JsonObject)?.values.orEmpty().any { (it as? JsonArray).orEmpty().isNotEmpty() }

    /** Null when the service has no such thing: a like on Simkl. */
    fun request(event: TrackingEvent, title: Tracked, token: String): Request? {
        fun list(extra: JsonObjectBuilder.() -> Unit = {}) = buildJsonObject { putJsonArray(if (title.isFilm) "movies" else "shows") { addJsonObject { media(title); extra() } } }
        return when (event) {
            is TrackingEvent.Started -> api("/scrobble/start", scrobble(title, event.percent), token)
            is TrackingEvent.Paused -> api("/scrobble/pause", scrobble(title, event.percent), token)
            is TrackingEvent.Stopped -> api("/scrobble/stop", scrobble(title, event.percent), token)
            is TrackingEvent.Watched -> {
                val at = Instant.ofEpochSecond(event.at / 1000).toString()
                val episode = title.episode
                api("/sync/history", when {
                    episode == null -> list { put("watched_at", at) }
                    // Trakt names an episode by its own number alone, which is all there is when the series' is missing.
                    isTrakt && title.ids.isEmpty && !episode.ids.isEmpty -> buildJsonObject { putJsonArray("episodes") { addJsonObject { ids(episode.ids); put("watched_at", at) } } }
                    else -> list { putJsonArray("seasons") { addJsonObject { put("number", episode.season); putJsonArray("episodes") { addJsonObject { put("number", episode.number); put("watched_at", at) } } } } }
                }, token)
            }
            is TrackingEvent.Rated -> api("/sync/ratings", list { put("rating", event.score.coerceIn(1, 10)) }, token)
            TrackingEvent.Unrated -> api("/sync/ratings/remove", list(), token)
            is TrackingEvent.Liked -> if (service.hasLikes) api(if (event.liked) "/sync/favorites" else "/sync/favorites/remove", list(), token) else null
        }
    }
    private fun scrobble(title: Tracked, percent: Double) = buildJsonObject {
        put("progress", (percent.coerceIn(0.0, 100.0) * 100).roundToInt() / 100.0)
        putJsonObject(if (title.isFilm) "movie" else "show") { media(title) }
        title.episode?.let { episode -> putJsonObject("episode") { put("season", episode.season); put("number", episode.number); ids(episode.ids) } }
    }
    private fun JsonObjectBuilder.media(title: Tracked) { put("title", title.name); title.year?.let { put("year", it) }; ids(title.ids) }
    private fun JsonObjectBuilder.ids(ids: Ids) { if (!ids.isEmpty) putJsonObject("ids") { ids.imdb?.let { put("imdb", it) }; ids.tmdb?.let { put("tmdb", it) }; ids.tvdb?.let { put("tvdb", it) } } }

    private fun api(path: String, body: JsonObject, token: String): Request {
        val host = base ?: if (isTrakt) "https://api.trakt.tv" else "https://api.simkl.com"
        val url = if (isTrakt) ServiceHttp.url(host + path) else ServiceHttp.url(host + path, "client_id" to clientId, "app-name" to "tribune", "app-version" to BuildConfig.VERSION_NAME)
        return Request.Builder().url(url).post(body.toString().toRequestBody(JSON)).header("Authorization", "Bearer $token")
            .apply { if (isTrakt) { header("trakt-api-version", "2"); header("trakt-api-key", clientId) } }.build()
    }
    private fun auth(path: String, vararg fields: Pair<String, String?>): Request {
        val known = fields.mapNotNull { (name, value) -> value?.let { name to it } }
        val body: RequestBody = if (isTrakt) ServiceJson.encodeToString(known.toMap()).toRequestBody(JSON) else FormBody.Builder().apply { known.forEach { (name, value) -> add(name, value) } }.build()
        return Request.Builder().url((base ?: if (isTrakt) "https://auth.trakt.tv" else "https://api.simkl.com") + path).post(body).build()
    }

    @Serializable private class CodeReply(val deviceCode: String, val userCode: String, val verificationUrl: String? = null, val verificationUri: String? = null, val verificationUriComplete: String? = null, val expiresIn: Double, val interval: Double? = null)
    @Serializable private class TokenReply(val accessToken: String, val refreshToken: String, val expiresIn: Double)
    @Serializable private class Failure(val error: String, val errorDescription: String? = null)

    companion object {
        private val JSON = "application/json".toMediaType()
        /** Without the spaces, line breaks and invisible characters a copy can bring along, even in its middle. */
        fun cleaned(typed: String) = typed.filterNot { it.isWhitespace() || it.isISOControl() || Character.getType(it) == Character.FORMAT.toInt() || it == '\u00A0' }
    }
}
