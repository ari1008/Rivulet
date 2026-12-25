// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.services

import com.ari1008.tribune.catalog.StreamingPlatform
import kotlinx.serialization.Serializable
import okhttp3.Request

/** themoviedb.org with the person's own key: where titles stream, from JustWatch's data. */
class TmdbClient(private val key: String, private val http: ServiceHttp, private val api: String = "https://api.themoviedb.org/3") {
    /** Throws `WrongAccount` for a key TMDB does not know. */
    suspend fun check() { ask("authentication") }

    /** The services that include the title in [region], with a subscription or with ads. Renting and buying do not count. */
    suspend fun platforms(isFilm: Boolean, id: Int, region: String): Set<StreamingPlatform> {
        val offers = try { ask("${if (isFilm) "movie" else "tv"}/$id/watch/providers").read<Reply>(SnakeJson).results[region] } catch (e: ServiceError.Http) {
            // TMDB took the title out: it streams nowhere.
            if (e.status == 404) null else throw e
        }
        val names = (offers?.flatrate.orEmpty() + offers?.ads.orEmpty()).map { it.providerName }
        return StreamingPlatform.entries.filterTo(HashSet()) { platform -> names.any(platform::isProvider) }
    }

    /** TMDB gives a short key and a long token; people paste either. */
    private suspend fun ask(path: String): ServiceHttp.Answer {
        val isToken = key.length > 40
        val url = ServiceHttp.url("$api/$path", "api_key" to key.takeIf { !isToken })
        return http.ask(Request.Builder().url(url).apply { if (isToken) header("Authorization", "Bearer $key") }.build()).checked()
    }

    @Serializable private class Reply(val results: Map<String, Offers> = emptyMap())
    @Serializable private class Offers(val flatrate: List<Provider> = emptyList(), val ads: List<Provider> = emptyList())
    @Serializable private class Provider(val providerName: String = "")
}
