// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.catalog.CatalogPage
import java.security.MessageDigest

/** Tells the ids of one server from another's: two of them often call different films "12". */
class ServerTag(val name: String) {
    private val prefix = "@$name:"
    fun on(id: String) = "$prefix$id"
    fun off(id: String) = id.removePrefix(prefix)
    fun isOn(id: String) = id.startsWith(prefix)

    /** A Plex picture names no server, so each has its own stand-in for the address. */
    private val host = PlexRoute.host(name)
    fun on(picture: Picture): Picture = if (picture.address.startsWith(PLAIN)) picture.copy(address = "http://$host/" + picture.address.removePrefix(PLAIN)) else picture

    companion object {
        private val PLAIN = PlexRoute.address("")
        /** The same for good, so that what the device keeps of a server is found again after signing out and in. */
        fun of(owner: String) = ServerTag(MessageDigest.getInstance("SHA-256").digest(owner.toByteArray()).take(4).joinToString("") { "%02x".format(it) })
        /** Which server an id is of; null for the one whose ids are left alone. */
        fun nameOn(id: String): String? = if (id.startsWith('@')) id.substringAfter('@').substringBefore(':') else null
    }
}

/** [inner] as the app sees it next to others: every id it gives carries its tag, and every id it is given loses it. */
class TaggedServer(val inner: MediaServer, val tag: ServerTag) : MediaServer by inner {
    override val parts: List<MediaServer> get() = listOf(this)
    override fun of(id: String): MediaServer = this

    // Tags put on

    private fun Picture?.on() = this?.let(tag::on)
    private fun Library.on() = copy(id = tag.on(id))
    private fun Library.off() = copy(id = tag.off(id))
    private fun Title.on(): Title = copy(
        id = tag.on(id), seriesId = seriesId?.let(tag::on), seasonId = seasonId?.let(tag::on),
        poster = poster.on(), backdrop = backdrop.on(), still = still.on(), logo = logo.on(), song = song?.on(),
    )
    private fun Title.off(): Title = copy(id = tag.off(id), seriesId = seriesId?.let(tag::off), seasonId = seasonId?.let(tag::off))
    private fun Song.on() = copy(id = tag.on(id), artistId = artistId?.let(tag::on), albumId = albumId?.let(tag::on), picture = picture.on())
    private fun Album.on() = copy(id = tag.on(id), artistId = artistId?.let(tag::on), picture = picture.on())
    private fun Artist.on() = copy(id = tag.on(id), picture = picture.on())
    private fun Photo.on() = copy(id = tag.on(id), thumb = thumb.on(), full = full.on())
    private fun List<Title>.on() = map { it.on() }
    private fun <T> Slice<T>.each(how: (T) -> T) = Slice(items.map(how), total)

    // The library

    override suspend fun libraries() = inner.libraries().map { it.on() }
    override suspend fun entries(library: Library, start: Int, limit: Int): CatalogPage = inner.entries(library.off(), start, limit).let { page ->
        CatalogPage(page.entries.map { e -> e.copy(title = e.title.on(), credits = e.credits.map { it.copy(person = it.person.copy(id = tag.on(it.person.id), picture = it.person.picture.on())) }) }, page.total, page.read)
    }
    override suspend fun home() = inner.home().let { home -> Home(home.featured?.on(), home.resume.on(), home.rows.map { Row(it.library.on(), it.titles.on()) }, home.libraries.map { it.on() }) }
    override suspend fun sagas() = inner.sagas().on()
    override suspend fun saga(id: String) = inner.saga(tag.off(id)).on()
    override suspend fun titles(library: Library, sort: Sort, unwatchedOnly: Boolean, start: Int, limit: Int) =
        inner.titles(library.off(), sort, unwatchedOnly, start, limit).let { TitlePage(it.titles.on(), it.total) }
    override suspend fun search(text: String) = inner.search(text).on()
    override suspend fun favorites() = inner.favorites().on()
    override suspend fun withPerson(id: String) = inner.withPerson(tag.off(id)).on()
    override suspend fun detail(id: String) = inner.detail(tag.off(id)).let { d -> d.copy(title = d.title.on(), people = d.people.map { it.copy(id = tag.on(it.id), picture = it.picture.on()) }) }
    override suspend fun seasons(seriesId: String) = inner.seasons(tag.off(seriesId)).on()
    override suspend fun episodes(seriesId: String, seasonId: String?) = inner.episodes(tag.off(seriesId), seasonId?.let(tag::off)).on()
    override suspend fun nextUp(seriesId: String) = inner.nextUp(tag.off(seriesId))?.on()
    override suspend fun similar(id: String) = inner.similar(tag.off(id)).on()
    override suspend fun setPlayed(id: String, played: Boolean) = inner.setPlayed(tag.off(id), played)
    override suspend fun setFavorite(id: String, favorite: Boolean) = inner.setFavorite(tag.off(id), favorite)
    override suspend fun identity(title: Title, version: String?) = inner.identity(title.off(), version)
    override suspend fun after(episode: Title) = inner.after(episode.off())?.on()

    // Playback

    override suspend fun skips(id: String) = inner.skips(tag.off(id))
    override suspend fun playback(id: String, ask: (userId: String) -> PlaybackInfoRequest) = inner.playback(tag.off(id), ask)
    override fun fileUrl(titleId: String, source: EmbySource, session: String?) = inner.fileUrl(tag.off(titleId), source, session)
    override fun subtitleUrl(titleId: String, source: EmbySource, index: Int) = inner.subtitleUrl(tag.off(titleId), source, index)
    override fun file(titleId: String, version: String?) = inner.file(tag.off(titleId), version)
    override suspend fun report(event: PlaybackEvent, report: PlaybackReport) = inner.report(event, report.copy(itemId = tag.off(report.itemId)))

    override val downloads: ServerDownloads = object : ServerDownloads by inner.downloads {
        private val its = inner.downloads
        override suspend fun plan(id: String) = its.plan(tag.off(id)).let { DownloadPlan(it.title.on(), it.sources, it.skips) }
        override suspend fun ready(titleId: String, sourceId: String?) = its.ready(tag.off(titleId), sourceId)
        override fun original(titleId: String, sourceId: String?) = its.original(tag.off(titleId), sourceId)
        override fun subtitle(titleId: String, source: EmbySource, index: Int) = its.subtitle(tag.off(titleId), source, index)
        override suspend fun convert(titleId: String, sourceId: String?, kbps: Int) = its.convert(tag.off(titleId), sourceId, kbps)
        override suspend fun pieces(titleId: String, sourceId: String?, kbps: Int) = its.pieces(tag.off(titleId), sourceId, kbps)
        override suspend fun lastSeen(id: String) = its.lastSeen(tag.off(id))
        override suspend fun tell(id: String, positionMs: Long, isPlayed: Boolean) = its.tell(tag.off(id), positionMs, isPlayed)
    }

    override val music: MusicSource by lazy { object : MusicSource {
        private val its = inner.music
        /** A genre is an id too. */
        private fun MusicFilter.off() = copy(genre = genre?.let(tag::off))
        override suspend fun libraries() = its.libraries().map { it.on() }
        override suspend fun artists(library: Library, filter: MusicFilter, start: Int, limit: Int) = its.artists(library.off(), filter.off(), start, limit).each { it.on() }
        override suspend fun albums(library: Library, filter: MusicFilter, start: Int, limit: Int) = its.albums(library.off(), filter.off(), start, limit).each { it.on() }
        override suspend fun songs(library: Library, filter: MusicFilter, start: Int, limit: Int) = its.songs(library.off(), filter.off(), start, limit).each { it.on() }
        override suspend fun genres(library: Library) = its.genres(library.off()).map { it.copy(id = tag.on(it.id)) }
        override suspend fun search(text: String) = its.search(text).let { hits -> MusicHits(hits.artists.map { it.on() }, hits.albums.map { it.on() }, hits.songs.map { it.on() }) }
        override suspend fun artist(id: String) = its.artist(tag.off(id)).let { d -> d.copy(artist = d.artist.on(), albums = d.albums.map { it.on() }) }
        override suspend fun album(id: String) = its.album(tag.off(id)).let { d -> d.copy(album = d.album.on(), songs = d.songs.map { it.on() }) }
        override suspend fun songsOf(artistId: String) = its.songsOf(tag.off(artistId)).map { it.on() }
        override suspend fun playlists(library: Library) = its.playlists(library.off()).map { it.copy(id = tag.on(it.id), picture = it.picture.on()) }
        override suspend fun inPlaylist(id: String, start: Int, limit: Int) = its.inPlaylist(tag.off(id), start, limit).each { it.on() }
        override suspend fun addTo(playlist: String, songs: List<String>) = its.addTo(tag.off(playlist), songs.map(tag::off))
        override suspend fun create(name: String, songs: List<String>) = its.create(name, songs.map(tag::off))
        override suspend fun lyrics(songId: String) = its.lyrics(tag.off(songId))
        override suspend fun stream(songId: String, formats: SoundFormats, convert: Boolean) = its.stream(tag.off(songId), formats, convert)
    } }

    override val photos: PhotoSource by lazy { object : PhotoSource {
        private val its = inner.photos
        override val sorts get() = its.sorts
        override val hasPlaces get() = its.hasPlaces
        override suspend fun libraries() = its.libraries().map { it.on() }
        override suspend fun folders(library: String, folder: String?) = its.folders(tag.off(library), folder?.let(tag::off)).map { it.on() }
        override suspend fun photos(library: String, folder: String?, query: PhotoQuery, start: Int, limit: Int) = its.photos(tag.off(library), folder?.let(tag::off), query, start, limit).each { it.on() }
        override suspend fun years(library: String) = its.years(tag.off(library))
        override suspend fun details(photo: Photo) = its.details(photo.copy(id = tag.off(photo.id)))
    } }
}
