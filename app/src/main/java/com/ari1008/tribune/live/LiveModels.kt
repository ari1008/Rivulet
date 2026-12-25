// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import kotlinx.serialization.Serializable
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** Where the channels come from. Its login is kept encrypted and never written in a log, an error or the channel list. */
@Serializable
data class LiveSource(
    /** The panel of an Xtream subscription, or the address of an M3U list. */
    val address: String,
    val username: String = "", val password: String = "",
    /** An XMLTV guide typed by the person, for a list that names none. */
    val guide: String = "",
    val isXtream: Boolean = true,
    /** What the panel allows: "ts" plays everywhere, "m3u8" is the other. */
    val format: String = "ts",
    val connections: Int? = null,
    val expiresAt: Long? = null,
    /** The panel's own clock, which names the past of its channels. */
    val zone: String? = null,
) {
    private val panel: HttpUrl? get() = address.toHttpUrlOrNull()

    fun api(action: String?, vararg more: Pair<String, String>): HttpUrl? = endpoint("player_api.php")?.apply {
        if (action != null) addQueryParameter("action", action)
        more.forEach { (name, value) -> addQueryParameter(name, value) }
    }?.build()
    val guideUrl: String? get() = guide.ifEmpty { null } ?: if (isXtream) endpoint("xmltv.php")?.build()?.toString() else null

    private fun endpoint(name: String) = panel?.newBuilder()?.addPathSegment(name)?.addQueryParameter("username", username)?.addQueryParameter("password", password)

    /** Each part is one escaped segment, so a password holding `/` cannot change the path. */
    private fun file(folder: String, name: String): String? = panel?.newBuilder()?.addPathSegment(folder)?.addPathSegment(username)?.addPathSegment(password)?.addPathSegment(name)?.build()?.toString()
    fun stream(id: String): String? = file("live", "$id.$format")
    /** A film, or an episode of a series. */
    fun film(id: String, container: String?, isEpisode: Boolean): String? = file(if (isEpisode) "series" else "movie", "$id.${container ?: "mp4"}")

    companion object {
        private val ENDPOINTS = listOf("/player_api.php", "/get.php", "/xmltv.php", "/panel_api.php")

        /** What was typed or pasted. A `get.php?username=…&password=…` link, the usual way to be given a subscription, fills in the login. */
        fun xtream(typed: String, username: String, password: String): LiveSource? {
            val text = typed.trim().let { if ("://" in it) it else "http://$it" }
            val url = text.toHttpUrlOrNull() ?: return null
            val end = ENDPOINTS.map { url.encodedPath.indexOf(it, ignoreCase = true) }.filter { it >= 0 }.minOrNull()
            val path = (if (end != null) url.encodedPath.take(end) else url.encodedPath).trimEnd('/')
            fun given(name: String) = url.queryParameter(name)?.ifEmpty { null }
            val user = username.trim().ifEmpty { given("username") } ?: return null
            val pass = password.trim().ifEmpty { given("password") } ?: return null
            return LiveSource(url.newBuilder().encodedPath(path.ifEmpty { "/" }).query(null).fragment(null).build().toString(), user, pass)
        }

        fun playlist(typed: String, guide: String): LiveSource? {
            fun full(text: String) = text.trim().let { if (it.isEmpty() || "://" in it) it else "http://$it" }
            if (full(typed).toHttpUrlOrNull() == null) return null
            return LiveSource(full(typed), guide = full(guide), isXtream = false)
        }
    }
}

/** One channel. A subscription can list 50,000 of them, so it holds what a row shows and nothing it can work out. */
class Channel(
    /** Survives a new reading of the list: the panel's stream id, or the list's own id and name. */
    val id: String,
    val name: String,
    val logo: String?,
    val group: String?,
    val number: Int?,
    /** What the guide may call it, best first. */
    val guideNames: List<String>,
    /** Null for a subscription: its address holds the login and is made when it is played. */
    val url: String? = null,
    val headers: Map<String, String> = emptyMap(),
    /** The panel's own mark for pornography. */
    val isAdult: Boolean = false,
    /** Null when nothing it showed can be seen again. */
    val archive: ChannelArchive? = null,
    /** The provider's own name, whatever the person calls it: what finds its guide, its country and its copies. */
    val provided: String = name,
    /** The name was chosen by hand. */
    val isRenamed: Boolean = false,
    /** The copy of the station that keeps its past, which is not always the best picture. */
    val replayId: String = id,
) {
    /** The name without what a panel adds, but its quality, as a list may hold several copies: "FR| TF1 FHD" is "TF1 FHD". */
    val title: String by lazy(LazyThreadSafetyMode.PUBLICATION) {
        if (isRenamed || name != provided) name else listOfNotNull(ChannelName.title(name), ChannelName(name).quality?.label).joinToString(" ")
    }

    fun renamed(to: String) = Channel(id, to, logo, group, number, guideNames, url, headers, isAdult, archive, provided, isRenamed = true, replayId)
    /** A station under its own name, on the page that gathers its copies. */
    fun shownAs(name: String, logo: String?, keeper: Channel?) =
        Channel(id, if (isRenamed) this.name else name, logo ?: this.logo, group, number, guideNames, url, headers, isAdult, keeper?.archive, provided, isRenamed, keeper?.id ?: id)
    fun numbered(id: String) = Channel(id, name, logo, group, number, guideNames, url, headers, isAdult, archive, provided, isRenamed)
}

data class Programme(
    val start: Long, val stop: Long, val title: String,
    val subtitle: String? = null, val about: String? = null, val category: String? = null, val picture: String? = null,
) {
    fun isOn(now: Long) = now in start until stop
    fun progress(now: Long) = if (stop > start) ((now - start).toFloat() / (stop - start)).coerceIn(0f, 1f) else 0f
}

sealed class LiveError : Exception() {
    class WrongLogin : LiveError()
    class Expired : LiveError()
    class Blocked : LiveError()
    class NotAList : LiveError()
    class Http(val status: Int) : LiveError()
    class Unreachable : LiveError()
    /** Off, or already playing somewhere else. */
    class LineBusy : LiveError()
}
