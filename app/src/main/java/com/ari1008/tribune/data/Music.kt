// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import kotlinx.serialization.Serializable

data class Artist(val id: String, val name: String, val picture: Picture?, val favorite: Boolean = false)
data class Album(
    val id: String, val name: String, val artist: String?, val artistId: String?, val year: Int? = null, val picture: Picture? = null, val songs: Int? = null, val favorite: Boolean = false,
)
/** One track. [artist] is its own, which differs from the album's on a compilation. */
@Serializable data class Song(
    val id: String, val name: String, val artist: String? = null, val artistId: String? = null, val album: String? = null, val albumId: String? = null,
    val number: Int? = null, val disc: Int? = null, val durationMs: Long = 0, val picture: Picture? = null, val favorite: Boolean = false,
)
/** As the downloads know it. */
fun Song.asTitle() = Title(id, Kind.SONG, name, runtimeMs = durationMs, poster = picture, song = copy(picture = null, favorite = false))
/** The song of a download, with the cover kept beside it. */
fun Title.asSong(): Song? = song?.copy(picture = poster)

/** A smart one is filled by the server's own rules, and takes nothing. */
data class Playlist(val id: String, val name: String, val picture: Picture?, val songs: Int, val isSmart: Boolean = false)
data class Genre(val id: String, val name: String)

data class ArtistDetail(val artist: Artist, val about: String?, val albums: List<Album>)
data class AlbumDetail(val album: Album, val genres: List<String>, val songs: List<Song>)
data class LyricLine(val atMs: Long, val text: String)
data class MusicHits(val artists: List<Artist> = emptyList(), val albums: List<Album> = emptyList(), val songs: List<Song> = emptyList()) {
    val isEmpty get() = artists.isEmpty() && albums.isEmpty() && songs.isEmpty()
}

/** A part of a longer list. */
class Slice<out T>(val items: List<T>, val total: Int)

enum class MusicSort { TITLE, ARTIST, ALBUM, YEAR, ADDED, PLAYED, RANDOM }
data class MusicFilter(val sort: MusicSort = MusicSort.TITLE, val genre: String? = null, val favorites: Boolean = false)

/** What this device plays by itself, in the servers' words. */
class SoundFormats(val containers: List<String>, val codecs: List<String>) {
    fun reads(codec: String?): Boolean = codec == null || codec.lowercase() in codecs || codec.startsWith("pcm") && "pcm" in codecs
}

/** How a song is read. [gain] brings it to the loudness of the others, in decibels. The address holds the token: never log it. */
class SongStream(val url: String, val isConverted: Boolean, val sourceId: String?, val session: String, val gain: Double? = null)

/** What a server is asked about music. */
interface MusicSource {
    suspend fun libraries(): List<Library>
    suspend fun artists(library: Library, filter: MusicFilter, start: Int, limit: Int = PAGE): Slice<Artist>
    suspend fun albums(library: Library, filter: MusicFilter, start: Int, limit: Int = PAGE): Slice<Album>
    suspend fun songs(library: Library, filter: MusicFilter, start: Int, limit: Int = PAGE): Slice<Song>
    suspend fun genres(library: Library): List<Genre>
    suspend fun search(text: String): MusicHits

    suspend fun artist(id: String): ArtistDetail
    suspend fun album(id: String): AlbumDetail
    suspend fun songsOf(artistId: String): List<Song>

    suspend fun playlists(library: Library): List<Playlist>
    suspend fun inPlaylist(id: String, start: Int, limit: Int = PAGE): Slice<Song>
    suspend fun addTo(playlist: String, songs: List<String>)
    suspend fun create(name: String, songs: List<String>)

    /** The lines and when each is sung. Null when the server has none, or not their times. */
    suspend fun lyrics(songId: String): List<LyricLine>?
    /** [convert] when the device turned out not to read the file. */
    suspend fun stream(songId: String, formats: SoundFormats, convert: Boolean): SongStream

    companion object { const val PAGE = 100 }
}

/** Every song of a list, page after page, up to [most]. */
suspend fun <T> all(most: Int = 2_000, page: suspend (start: Int) -> Slice<T>): List<T> = buildList {
    while (size < most) {
        val next = page(size)
        addAll(next.items)
        if (next.items.isEmpty() || size >= next.total) break
    }
}

/** The lines of a subtitle file, which is how Emby gives the words of a song. Null when nothing says when each is sung. */
fun lyricsOf(srt: String): List<LyricLine>? {
    val lines = srt.removePrefix("\uFEFF").replace("\r\n", "\n").split("\n\n").mapNotNull { block ->
        val rows = block.lines()
        val time = rows.indexOfFirst { "-->" in it }
        if (time < 0) return@mapNotNull null
        val parts = rows[time].substringBefore("-->").trim().replace(',', '.').split(':').map { it.toDoubleOrNull() ?: return@mapNotNull null }
        if (parts.size != 3) return@mapNotNull null
        LyricLine(((parts[0] * 3600 + parts[1] * 60 + parts[2]) * 1000).toLong(), rows.drop(time + 1).joinToString(" ").trim())
    }
    return lines.takeIf { all -> all.any { it.atMs > 0 } }
}
