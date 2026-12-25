// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.BuildConfig
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap

/**
 * Where the Plex server is right now. It is reached at one address at home and another away, and wants its token even for
 * a poster. So what the app keeps names no server and no token, only [HOST]; both are put in as the request leaves.
 */
class PlexRoute : Interceptor {
    class Way(val base: HttpUrl, val token: String)
    private val ways = ConcurrentHashMap<String, Way>()
    /** [host] stands for one server, as there may be several. */
    operator fun set(host: String, way: Way) { ways[host] = way }
    operator fun get(host: String): Way? = ways[host]

    override fun intercept(chain: Interceptor.Chain): Response {
        val asked = chain.request()
        if (!asked.url.host.endsWith(HOST)) return chain.proceed(asked)
        val now = ways[asked.url.host] ?: throw IOException("No Plex server")
        // The answer keeps the address asked for: the next pieces of a stream are found from it.
        return chain.proceed(asked.newBuilder().url(real(asked.url, now)).build()).newBuilder().request(asked).build()
    }

    companion object {
        const val HOST = "plex.invalid"
        fun host(tag: String?) = if (tag == null) HOST else "$tag.$HOST"
        /** An address of the server as the app keeps it. */
        fun address(path: String, host: String = HOST) = "http://$host/${path.trimStart('/')}"

        internal fun real(url: HttpUrl, way: Way): HttpUrl {
            val width = url.queryParameter("MaxWidth")
            // The token goes in the address and not in a header, which would follow a redirection to another machine.
            if (width == null) return way.base.newBuilder().addEncodedPathSegments(url.encodedPath.trimStart('/')).encodedQuery(url.encodedQuery).setQueryParameter("X-Plex-Token", way.token).build()
            val picture = url.newBuilder().removeAllQueryParameters("MaxWidth").removeAllQueryParameters("Quality").build()
            // The server fits it inside the box: a poster is the tallest shape there is.
            return way.base.newBuilder().addPathSegments("photo/:/transcode").addQueryParameter("url", picture.encodedPath + picture.encodedQuery?.let { "?$it" }.orEmpty())
                .addQueryParameter("width", width).addQueryParameter("height", "${width.toInt() * 3 / 2}").addQueryParameter("X-Plex-Token", way.token).build()
        }

        /** What Plex wants to know of the app, in a header or in an address. */
        fun names(device: Device) = listOf(
            "X-Plex-Client-Identifier" to device.id, "X-Plex-Product" to "Tribune", "X-Plex-Version" to BuildConfig.VERSION_NAME,
            // Headers take plain letters only.
            "X-Plex-Platform" to "Android", "X-Plex-Device" to "Android", "X-Plex-Device-Name" to device.name.filter { it in ' '..'~' }.ifBlank { "Android" },
        )
        fun base(address: String): HttpUrl = address.trimEnd('/').plus("/").toHttpUrl()
    }
}
