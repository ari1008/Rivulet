// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.downloads

import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.SkipRange
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.locks.AdultShield
import kotlinx.serialization.Serializable

/** Waiting is a state, never a failure: only [FAILED] and [PAUSED] need the person. */
enum class DownloadState { WAITING, NO_WIFI, NO_ANSWER, LINE_BUSY, PREPARING, RUNNING, PAUSED, FAILED, DONE }

enum class Trouble { NO_SPACE, NOT_ALLOWED, SIGNED_OUT, GONE, NOT_CONVERTED, REFUSED, OTHER }

/** A subtitle saved beside the film. */
@Serializable data class SideFile(val file: String, val language: String? = null, val name: String? = null)

/** One title kept on this device. It never holds an address or a token: the address is built each time it is asked for. */
@Serializable data class Download(
    val id: String,
    /** The server and its account, or the subscription. */
    val owner: String,
    val title: Title,
    /** What the server is asked to bring it down to, in kbps. 0 is the file as it is. */
    val quality: Int = 0,
    val sourceId: String? = null,
    val state: DownloadState = DownloadState.WAITING,
    val trouble: Trouble? = null,
    val received: Long = 0,
    val total: Long? = null,
    /** How far the server's conversion is, from 0 to 100. */
    val prepared: Int = 0,
    /** What the server says this very file is: when it changes, the download starts over. */
    val tag: String? = null,
    val file: String? = null,
    val subtitles: List<SideFile> = emptyList(),
    val skips: List<SkipRange> = emptyList(),
    val job: Conversion? = null,
    /** Set when the smaller copy comes in pieces instead. */
    val pieces: Pieces? = null,
    val refusals: Int = 0,
    /** The subscription's folders it is in, so that it stays behind the lock with no list at hand. */
    val folders: List<String> = emptyList(),
    val isAdult: Boolean = false,
    /** This device has no decoder for any of its sound tracks. */
    val isSilent: Boolean = false,
) {
    val isPanel get() = title.id.startsWith(PanelId.SOURCE)
    val isOver get() = state == DownloadState.DONE || state == DownloadState.FAILED || state == DownloadState.PAUSED
    val progress: Float? get() = if (pieces != null) pieces.done.toFloat() / pieces.of.coerceAtLeast(1) else total?.takeIf { it > 0 }?.let { (received.toFloat() / it).coerceIn(0f, 1f) }
    /** The server's half first, then the transfer. */
    val overall: Float get() = when {
        state == DownloadState.DONE -> 1f
        job == null -> progress ?: 0f
        received == 0L -> prepared / 200f
        else -> 0.5f + (progress ?: 0f) / 2
    }

    fun isHidden(shield: AdultShield) = isPanel && shield.hides(folders, isAdult)
}

/** A smaller copy the server makes first: the job, and its one item, which carries the file. */
@Serializable data class Conversion(val job: String, val item: String)
/** How many pieces are here whole, and the size they make: what follows them in the file was cut short. */
@Serializable data class Pieces(val done: Int = 0, val of: Int = 0, val bytes: Long = 0) {
    /** What the whole film should weigh, once there is enough to tell. */
    val expected: Long? get() = if (done < 5) null else bytes / done * of
}

/** Where someone stopped in a downloaded title, until the server has been told. */
@Serializable data class Seen(val owner: String, val title: String, val positionMs: Long, val durationMs: Long, val isPlayed: Boolean, val at: Long)

@Serializable data class DownloadsFile(val downloads: List<Download> = emptyList(), val seen: List<Seen> = emptyList())

/** The decisions that need no file, network or screen. */
object DownloadRules {
    const val REFUSALS = 6
    /** Left free on the device: a phone with no space at all misbehaves. */
    const val MARGIN = 300_000_000L

    /** A panel that refuses a file is asked again later and later: asking every few seconds gets an account banned. */
    fun refusalWaitMs(refusals: Int): Long = (30_000L shl (refusals - 1).coerceIn(0, 10)).coerceAtMost(600_000)

    /** The whole file's size from an answer: a range's total, else a full answer's length. */
    fun total(status: Int, range: String?, length: Long): Long? =
        range?.substringAfterLast('/', "")?.toLongOrNull() ?: length.takeIf { status == 200 && it > 0 }

    /** Why it is over, or null when it is worth asking again later. */
    fun trouble(status: Int): Trouble? = when (status) {
        401 -> Trouble.SIGNED_OUT
        403 -> Trouble.NOT_ALLOWED
        404, 410 -> Trouble.GONE
        408, 429 -> null
        in 400..499 -> Trouble.REFUSED
        else -> null
    }

    /** The next episodes to watch: after the last one seen, else those never seen. Specials have no place in the order. */
    fun next(episodes: List<Title>, count: Int): List<Title> {
        val ordered = episodes.filter { (it.seasonNumber ?: 0) > 0 }.sortedWith(ORDER)
        val after = ordered.drop(ordered.indexOfLast { it.played } + 1)
        return after.ifEmpty { ordered.filter { !it.played } }.take(count)
    }

    /** The downloaded episode that follows, in the same series. */
    fun after(episode: Title, owner: String, all: List<Download>): Download? = if (episode.seriesId == null) null else all
        .filter { it.state == DownloadState.DONE && it.owner == owner && it.title.kind == Kind.EPISODE && it.title.seriesId == episode.seriesId }
        .filter { ORDER.compare(it.title, episode) > 0 }
        .minWithOrNull { a, b -> ORDER.compare(a.title, b.title) }

    /** One entry for each title: the latest place, and seen if it ever was. */
    fun note(all: List<Seen>, new: Seen): List<Seen> {
        val old = all.firstOrNull { it.owner == new.owner && it.title == new.title } ?: return all + new
        val latest = if (new.at >= old.at) new else old
        return all - old + latest.copy(isPlayed = old.isPlayed || new.isPlayed)
    }

    /** Files that no download owns: what a crash left behind. */
    fun orphans(names: List<String>, all: List<Download>): List<String> {
        val owned = all.mapTo(HashSet()) { it.id }
        return names.filter { it.substringBefore('.') !in owned }
    }

    private val ORDER = compareBy<Title>({ it.seasonNumber ?: 0 }, { it.number ?: 0 })
}
