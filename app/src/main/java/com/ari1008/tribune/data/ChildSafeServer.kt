// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import android.util.LruCache
import com.ari1008.tribune.alerts.LikedTitle
import com.ari1008.tribune.catalog.CatalogPage
import com.ari1008.tribune.people.AgeRating
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit

/**
 * A server as a child sees it: the films and series rated for their age. Every list goes through [kept]. A title with no
 * known rating stays out, and so do music and photos.
 */
class ChildSafeServer(private val inner: MediaServer, private val age: Int) : MediaServer by inner {
    override val parts: List<MediaServer> get() = listOf(this)
    override fun of(id: String): MediaServer = this
    /** The same server user seen by an adult has pages of their own, which must not show here. */
    override val remembered = LruCache<String, Any>(60)

    // What suits

    /** What each series is rated, asked once. */
    private val ratings = ConcurrentHashMap<String, String>()
    /** Titles already let through, which open and play without asking again. */
    private val known: MutableSet<String> = ConcurrentHashMap.newKeySet()
    private val few = Semaphore(6)

    private suspend fun rating(series: String): String? = ratings[series] ?: few.withPermit {
        // No answer may be a server out of reach for a moment: it is asked again next time.
        ratings[series] ?: try { inner.detail(series).title.ageRating?.also { ratings[series] = it } } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
    }

    /** The title, or null when it is not for them. An episode or a season follows its series: a mild episode of one for adults stays out. */
    private suspend fun suited(title: Title): Title? {
        val own = AgeRating.of(title.ageRating)
        if (own != null && own > age) return null
        if (title.kind != Kind.EPISODE && title.kind != Kind.SEASON) return title.takeIf { own != null }
        val rating = title.seriesId?.let { rating(it) }?.takeIf { AgeRating.of(it) != null } ?: title.ageRating
        // Kept with it, for a copy on the device to be judged without its server.
        return title.copy(ageRating = rating).takeIf { AgeRating.suits(rating, age) }
    }

    private suspend fun kept(titles: List<Title>): List<Title> = coroutineScope {
        titles.mapNotNull { it.seriesId?.takeIf { id -> !ratings.containsKey(id) } }.distinct().map { async { rating(it) } }.awaitAll()
        titles.mapNotNull { suited(it) }.also { all -> all.forEach { known += it.id } }
    }

    /** Fails for a title that is not for this child, whatever led to it: a link, a widget, a queue. */
    private suspend fun check(id: String) { if (id !in known) detail(id) }

    // Lists

    override suspend fun home(): Home {
        val home = inner.home()
        val rows = coroutineScope {
            home.rows.map { row -> async {
                val shown = kept(row.titles)
                // The last ones added may nearly all be for adults: then it looks further back.
                Row(row.library, if (shown.size >= SHORT_ROW) shown else further(row.library).takeIf { it.size > shown.size } ?: shown)
            } }.awaitAll().filter { it.titles.isNotEmpty() }
        }
        val featured = home.featured?.let { suited(it) } ?: rows.flatMap { it.titles.take(4) }.firstOrNull { it.backdrop != null && !it.played }
        return Home(featured, kept(home.resume), rows, home.libraries)
    }

    private suspend fun further(library: Library) = try { kept(inner.titles(library, Sort.ADDED, false, 0, 100).titles).take(24) } catch (_: ServerError) { emptyList() }

    private val turn = Mutex()
    private var listings = LinkedHashMap<String, List<Title>>()

    /** Read to its end before it is filtered, so that the pages and the count are those of what shows. */
    override suspend fun titles(library: Library, sort: Sort, unwatchedOnly: Boolean, start: Int, limit: Int): TitlePage {
        // A watched mark or a favourite that changed is in the lists.
        val key = "${inner.changes.value}|${library.id}|$sort|$unwatchedOnly"
        val all = turn.withLock {
            listings[key] ?: run {
                val read = ArrayList<Title>()
                do { val page = inner.titles(library, sort, unwatchedOnly, read.size, 500); read += page.titles } while (page.titles.isNotEmpty() && read.size < page.total)
                kept(read).also { listings[key] = it; while (listings.size > 4) listings.remove(listings.keys.first()) }
            }
        }
        return TitlePage(all.drop(start).take(limit), all.size)
    }

    override suspend fun entries(library: Library, start: Int, limit: Int): CatalogPage = inner.entries(library, start, limit).let { page ->
        CatalogPage(page.entries.filter { AgeRating.suits(it.title.ageRating, age) }, page.total, page.read)
    }
    override suspend fun sagas() = kept(inner.sagas())
    override suspend fun saga(id: String) = kept(inner.saga(id))
    override suspend fun liked() = emptyList<LikedTitle>()
    override suspend fun search(text: String) = kept(inner.search(text))
    override suspend fun favorites() = kept(inner.favorites())
    override suspend fun withPerson(id: String) = kept(inner.withPerson(id))
    override suspend fun similar(id: String) = kept(inner.similar(id))

    // One title

    override suspend fun detail(id: String): TitleDetail {
        val detail = inner.detail(id)
        val title = suited(detail.title) ?: throw ServerError.NotFound()
        known += id
        return detail.copy(title = title)
    }
    override suspend fun seasons(seriesId: String) = kept(inner.seasons(seriesId))
    override suspend fun episodes(seriesId: String, seasonId: String?) = kept(inner.episodes(seriesId, seasonId))
    override suspend fun nextUp(seriesId: String) = inner.nextUp(seriesId)?.let { kept(listOf(it)).firstOrNull() }
    override suspend fun after(episode: Title) = inner.after(episode)?.let { kept(listOf(it)).firstOrNull() }
    override suspend fun playback(id: String, ask: (userId: String) -> PlaybackInfoRequest): PlaybackInfo { check(id); return inner.playback(id, ask) }

    override val downloads: ServerDownloads = object : ServerDownloads by inner.downloads {
        override suspend fun plan(id: String): DownloadPlan = inner.downloads.plan(id).let { plan ->
            DownloadPlan(suited(plan.title) ?: throw ServerError.NotFound(), plan.sources, plan.skips)
        }
    }

    // Nothing says whom a song or a photo is for

    override val music: MusicSource = object : MusicSource by inner.music {
        override suspend fun libraries() = emptyList<Library>()
        override suspend fun search(text: String) = MusicHits(emptyList(), emptyList(), emptyList())
        override suspend fun stream(songId: String, formats: SoundFormats, convert: Boolean) = throw ServerError.NotFound()
    }
    override val photos: PhotoSource = object : PhotoSource by inner.photos {
        override suspend fun libraries() = emptyList<Library>()
        override suspend fun photos(library: String, folder: String?, query: PhotoQuery, start: Int, limit: Int) = Slice(emptyList<Photo>(), 0)
    }

    private companion object { const val SHORT_ROW = 8 }
}
