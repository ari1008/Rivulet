// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.subtitles

import com.ari1008.tribune.data.Identity

/** In the order their copies of one subtitle are tried. */
enum class SubtitleService(val title: String, val keyPage: String?) {
    SUBVAULT("Subvault", null),
    SUBDL("SubDL", "https://subdl.com/panel/api"),
    SUBSOURCE("SubSource", "https://subsource.net/dashboard/api"),
    OPENSUBTITLES("OpenSubtitles.com", "https://www.opensubtitles.com/en/consumers"),
}

data class OnlineSubtitle(
    val service: SubtitleService,
    /** What the service wants back to download it. */
    val fileId: String,
    /** Two letters. */
    val language: String,
    /** The releases it was made for, as the service names them. */
    val releases: List<String> = emptyList(),
    val isHearingImpaired: Boolean = false,
    /** Only the lines in a foreign language. */
    val isForced: Boolean = false,
    val isMachineMade: Boolean = false,
    /** Made for this very file. */
    val matchesHash: Boolean = false,
    val isTrusted: Boolean = false,
    val downloads: Int = 0,
    val framesPerSecond: Double? = null,
) {
    val id get() = "${service.name}:$fileId"
}

/** Never holds an address or an answer: a key can be in either. */
sealed class SubtitleError : Exception() {
    class Unreachable : SubtitleError()
    class WrongAccount : SubtitleError()
    class DailyLimit : SubtitleError()
    class TooMany : SubtitleError()
    class Http(val status: Int) : SubtitleError()
    /** The answer holds no subtitle the player can read. */
    class Unreadable : SubtitleError()
}

data class SubtitleQuery(
    val title: Identity,
    /** OpenSubtitles' fingerprint of the file. */
    val fileHash: String? = null,
    /** Two letters each, the preferred one first. */
    val languages: List<String>,
)

/** One service. A title it does not have is an empty list. */
interface SubtitleSource {
    val service: SubtitleService
    suspend fun search(query: SubtitleQuery): List<OnlineSubtitle>
    /** The file as the service sends it: a subtitle, or a zip of subtitles. */
    suspend fun download(subtitle: OnlineSubtitle): ByteArray
    /** Asks the service whether it takes this account. */
    suspend fun check() = Unit
}
