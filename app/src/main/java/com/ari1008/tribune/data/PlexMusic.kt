// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import java.util.UUID
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl.Companion.toHttpUrl

/** The music of a Plex server. */
class PlexMusic(private val server: PlexServer) : MusicSource {
    private fun isLiked(item: PlexItem) = (item.userRating ?: 0.0) > PlexMapper.LIKED
    private fun artistOf(item: PlexItem) = Artist(item.ratingKey.orEmpty(), item.title, PlexMapper.picture(item.thumb), isLiked(item))
    private fun albumOf(item: PlexItem) = Album(item.ratingKey.orEmpty(), item.title, item.parentTitle, item.parentRatingKey, item.year, PlexMapper.picture(item.thumb ?: item.parentThumb), item.leafCount, isLiked(item))
    private fun songOf(item: PlexItem) = Song(
        // On a compilation the album's artist is "Various", and the song's own is here.
        item.ratingKey.orEmpty(), item.title, item.originalTitle?.ifBlank { null } ?: item.grandparentTitle, item.grandparentRatingKey, item.parentTitle, item.parentRatingKey, item.index, item.parentIndex,
        item.duration ?: 0, PlexMapper.picture(item.thumb ?: item.parentThumb ?: item.grandparentThumb), isLiked(item),
    )
    private fun playlistOf(item: PlexItem) = Playlist(item.ratingKey.orEmpty(), item.title, PlexMapper.picture(item.composite ?: item.thumb), item.leafCount ?: 0, item.isSmart)

    override suspend fun libraries() = server.get("library/sections").folders.filter { it.type == "artist" }.map { Library(it.key.orEmpty(), it.title.orEmpty(), Kind.MUSIC) }

    private fun sort(sort: MusicSort, type: Int): String {
        val inAlbum = "track.absoluteIndex,track.index,track.titleSort,track.id"
        return when (sort) {
            MusicSort.ADDED -> "addedAt:desc"
            MusicSort.RANDOM -> "random"
            MusicSort.ARTIST -> when (type) { ALBUMS -> "artist.titleSort,album.titleSort,album.index,album.id"; SONGS -> "artist.titleSort,album.titleSort,album.year,$inAlbum"; else -> "titleSort" }
            MusicSort.YEAR -> when (type) { ALBUMS -> "year:desc,titleSort"; SONGS -> "album.year:desc,album.titleSort,$inAlbum"; else -> "titleSort" }
            MusicSort.ALBUM -> if (type == SONGS) "album.titleSort,album.year,$inAlbum" else "titleSort"
            MusicSort.PLAYED -> if (type == SONGS) "viewCount:desc,titleSort" else "titleSort"
            MusicSort.TITLE -> "titleSort"
        }
    }

    private suspend fun <T> page(library: Library, type: Int, filter: MusicFilter, start: Int, limit: Int, of: (PlexItem) -> T): Slice<T> {
        val box = server.get(
            "library/sections/${library.id}/all", "type" to "$type", "sort" to sort(filter.sort, type), (if (type == ALBUMS) "genre" else "album.genre") to filter.genre,
            "userRating>>" to "${PlexMapper.LIKED.toInt()}".takeIf { filter.favorites }, "viewCount>>" to "0".takeIf { type == SONGS && filter.sort == MusicSort.PLAYED }, *paged(start, limit),
        )
        return Slice(box.items.map(of), box.totalSize ?: box.items.size)
    }
    private fun paged(start: Int, limit: Int): Array<Pair<String, String?>> = arrayOf("X-Plex-Container-Start" to "$start", "X-Plex-Container-Size" to "$limit")

    override suspend fun artists(library: Library, filter: MusicFilter, start: Int, limit: Int) = page(library, ARTISTS, filter, start, limit, ::artistOf)
    override suspend fun albums(library: Library, filter: MusicFilter, start: Int, limit: Int) = page(library, ALBUMS, filter, start, limit, ::albumOf)
    override suspend fun songs(library: Library, filter: MusicFilter, start: Int, limit: Int) = page(library, SONGS, filter, start, limit, ::songOf)
    /** Without the type, the server lists the genres of the artists. */
    override suspend fun genres(library: Library) = server.get("library/sections/${library.id}/genre", "type" to "$ALBUMS").folders.mapNotNull { Genre(it.key ?: return@mapNotNull null, it.title.orEmpty()) }

    override suspend fun search(text: String): MusicHits {
        val hubs = server.get("hubs/search", "query" to text, "limit" to "30").hubs
        fun of(type: String) = hubs.filter { it.type == type }.flatMap { it.items }.distinctBy { it.ratingKey }
        return MusicHits(of("artist").map(::artistOf), of("album").map(::albumOf), of("track").map(::songOf))
    }

    /** The albums are searched for: among an artist's own, a server that sorts them by kind leaves out singles and EPs. */
    override suspend fun artist(id: String): ArtistDetail {
        val item = server.item(id)
        val albums = item.librarySectionID?.let { server.get("library/sections/$it/all", "type" to "$ALBUMS", "artist.id" to id, "sort" to "year:desc,titleSort", *paged(0, 1000)).items }
            ?: server.get("library/metadata/$id/children").items.filter { it.type == "album" }
        return ArtistDetail(artistOf(item), item.summary?.ifBlank { null }, albums.map(::albumOf))
    }
    override suspend fun album(id: String): AlbumDetail {
        val item = server.item(id)
        return AlbumDetail(albumOf(item), item.genres.mapNotNull { it.tag }, server.get("library/metadata/$id/children").items.filter { it.type == "track" }.map(::songOf))
    }
    override suspend fun songsOf(artistId: String) = server.get("library/metadata/$artistId/allLeaves").items.map(::songOf)

    override suspend fun playlists(library: Library) = server.get("playlists", "playlistType" to "audio", "sectionID" to library.id, "sort" to "titleSort").items.map(::playlistOf)
    override suspend fun inPlaylist(id: String, start: Int, limit: Int): Slice<Song> {
        val box = server.get("playlists/$id/items", *paged(start, limit))
        return Slice(box.items.filter { it.type == "track" }.map(::songOf), box.totalSize ?: box.items.size)
    }
    private fun uri(songs: List<String>) = "uri" to "server://${server.account.serverId}/com.plexapp.plugins.library/library/metadata/${songs.joinToString(",")}"
    override suspend fun addTo(playlist: String, songs: List<String>) { server.send("PUT", "playlists/$playlist/items", uri(songs)); server.changed() }
    override suspend fun create(name: String, songs: List<String>) { server.send("POST", "playlists", "type" to "audio", "title" to name, "smart" to "0", uri(songs)); server.changed() }

    /** Only the server's own answer is read: the file itself comes in too many shapes. Many it lists are then not there. */
    override suspend fun lyrics(songId: String): List<LyricLine>? {
        val streams = server.item(songId).media.firstOrNull()?.parts?.firstOrNull()?.streams.orEmpty()
        for (key in streams.filter { it.streamType == 4 && it.codec == "lrc" }.mapNotNull { it.key }) {
            val lines = runCatching { PlexJson.decodeFromString<PlexLyricsAnswer>(server.send("GET", key.trimStart('/'))).box.lyrics.firstOrNull() }.getOrNull()?.lines.orEmpty()
                .mapNotNull { line -> LyricLine(line.startOffset ?: return@mapNotNull null, line.words.joinToString("") { it.text }.trim()) }.filter { it.text.isNotEmpty() }
            if (lines.isNotEmpty()) return lines
        }
        return null
    }

    override suspend fun stream(songId: String, formats: SoundFormats, convert: Boolean): SongStream {
        val item = server.itemForPlaying(songId)
        val session = UUID.randomUUID().toString()
        val sound = { media: PlexMedia -> media.parts.firstOrNull()?.streams?.firstOrNull { it.streamType == 2 } }
        val media = item.media.firstOrNull { formats.reads(sound(it)?.codec) } ?: item.media.firstOrNull() ?: throw ServerError.NotPlayable()
        val gain = sound(media)?.gain
        if (!convert && formats.reads(sound(media)?.codec)) {
            val address = PlexRoute.address(media.parts.firstOrNull()?.key ?: throw ServerError.NotPlayable()).toHttpUrl().newBuilder().addQueryParameter("X-Plex-Session-Identifier", session).build()
            return SongStream(address.toString(), false, media.id, session, gain)
        }
        val address = PlexRoute.address("music/:/transcode/universal/start.m3u8").toHttpUrl().newBuilder().apply {
            (server.names + listOf(
                "path" to "/library/metadata/$songId", "mediaIndex" to "${item.media.indexOf(media)}", "partIndex" to "0", "offset" to "0", "protocol" to "hls", "fastSeek" to "1",
                "directPlay" to "0", "directStream" to "0", "directStreamAudio" to "0", "audioCodec" to "aac", "audioBitrate" to "320", "audioChannels" to "2", "context" to "streaming", "location" to "lan",
                "session" to session, "hasMDE" to "1", "X-Plex-Client-Profile-Name" to "Generic",
                "X-Plex-Client-Profile-Extra" to "add-transcode-target(type=musicProfile&context=streaming&protocol=hls&container=mpegts&audioCodec=aac&replace=true)",
            )).forEach { (n, v) -> addQueryParameter(n, v) }
        }.build()
        return SongStream(address.toString(), true, media.id, session, gain)
    }

    private companion object { const val ARTISTS = 8; const val ALBUMS = 9; const val SONGS = 10 }
}

@Serializable private data class PlexLyricsAnswer(@SerialName("MediaContainer") val box: PlexLyricsBox = PlexLyricsBox())
@Serializable private data class PlexLyricsBox(@SerialName("Lyrics") val lyrics: List<PlexLyrics> = emptyList())
@Serializable private data class PlexLyrics(@SerialName("Line") val lines: List<PlexLyric> = emptyList())
@Serializable private data class PlexLyric(val startOffset: Long? = null, @SerialName("Span") val words: List<PlexWords> = emptyList())
@Serializable private data class PlexWords(val text: String = "")
