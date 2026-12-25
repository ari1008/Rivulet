// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

/** The music of an Emby or Jellyfin server. */
class EmbyMusic(private val server: EmbyServer) : MusicSource {
    private val isJellyfin = server.account.kind == ServerKind.JELLYFIN
    private val client get() = server.client
    private val user = "UserId" to server.account.userId

    private fun picture(id: String?, tag: String?): Picture? = if (id == null || tag == null) null else Picture(client.url("Items/$id/Images/Primary", listOf("Tag" to tag)).toString(), isSized = true)
    private fun own(item: EmbyItem) = picture(item.id, item.imageTags?.get("Primary"))

    private fun artistOf(item: EmbyItem) = Artist(item.id, item.name, own(item), item.userData?.isFavorite ?: false)
    private fun albumOf(item: EmbyItem) = Album(
        item.id, item.name, item.albumArtist ?: item.albumArtists?.firstOrNull()?.name, item.albumArtists?.firstOrNull()?.id, item.productionYear, own(item), item.childCount, item.userData?.isFavorite ?: false,
    )
    private fun songOf(item: EmbyItem) = Song(
        item.id, item.name, item.artistItems?.firstOrNull()?.name ?: item.albumArtist, item.albumArtists?.firstOrNull()?.id, item.album, item.albumId, item.indexNumber, item.parentIndexNumber,
        (item.runTimeTicks ?: 0) / TICKS_PER_MS, own(item) ?: picture(item.albumId, item.albumPrimaryImageTag), item.userData?.isFavorite ?: false,
    )
    private fun playlistOf(item: EmbyItem) = Playlist(item.id, item.name, own(item), item.childCount ?: 0)
    private fun <T> slice(result: ItemsResult, of: (EmbyItem) -> T) = Slice(result.items.map(of), result.totalRecordCount)

    override suspend fun libraries(): List<Library> = server.views().filter { it.collectionType == "music" }.map { Library(it.id, it.name, Kind.MUSIC) }

    /** One direction for each key: a lone "Descending" would turn them all around. */
    private fun sorted(sort: MusicSort, songs: Boolean): Array<Pair<String, String?>> {
        val inAlbum = "ParentIndexNumber,IndexNumber,SortName"
        val by = when (sort) {
            MusicSort.RANDOM -> "Random"
            MusicSort.ADDED -> "DateCreated,SortName"
            MusicSort.ARTIST -> if (songs) "AlbumArtist,Album,$inAlbum" else "AlbumArtist,SortName"
            MusicSort.YEAR -> if (songs) "ProductionYear,Album,$inAlbum" else "ProductionYear,SortName"
            MusicSort.ALBUM -> if (songs) "Album,$inAlbum" else "SortName"
            MusicSort.PLAYED -> if (songs) "PlayCount,SortName" else "SortName"
            MusicSort.TITLE -> "SortName"
        }
        val falls = sort == MusicSort.ADDED || sort == MusicSort.YEAR || sort == MusicSort.PLAYED && songs
        return arrayOf("SortBy" to by, "SortOrder" to by.split(',').indices.joinToString(",") { if (it == 0 && falls) "Descending" else "Ascending" })
    }
    private fun filtered(filter: MusicFilter, songs: Boolean): Array<Pair<String, String?>> = arrayOf(
        "GenreIds" to filter.genre,
        "Filters" to listOfNotNull("IsFavorite".takeIf { filter.favorites }, "IsPlayed".takeIf { songs && filter.sort == MusicSort.PLAYED }).joinToString(",").ifEmpty { null },
    )
    private fun paged(start: Int, limit: Int): Array<Pair<String, String?>> = arrayOf("StartIndex" to "$start", "Limit" to "$limit", "EnableTotalRecordCount" to "true")

    /** Those of the albums: asked for as plain items, the server adds every composer and guest. */
    override suspend fun artists(library: Library, filter: MusicFilter, start: Int, limit: Int) = slice(
        client.get("Artists/AlbumArtists", user, "ParentId" to library.id, *sorted(filter.sort, false), *filtered(filter, false), *paged(start, limit)), ::artistOf,
    )
    override suspend fun albums(library: Library, filter: MusicFilter, start: Int, limit: Int) = slice(items(
        "ParentId" to library.id, "IncludeItemTypes" to "MusicAlbum", ALBUM, *sorted(filter.sort, false), *filtered(filter, false), *paged(start, limit),
    ), ::albumOf)
    override suspend fun songs(library: Library, filter: MusicFilter, start: Int, limit: Int) = slice(items(
        "ParentId" to library.id, "IncludeItemTypes" to "Audio", *sorted(filter.sort, true), *filtered(filter, true), *paged(start, limit),
    ), ::songOf)

    private suspend fun items(vararg query: Pair<String, String?>): ItemsResult = client.get(server.userItems, "Recursive" to "true", *query)

    /** Of the albums, as that is what a genre opens. Emby's list takes no kind of item. */
    override suspend fun genres(library: Library): List<Genre> = (
        if (isJellyfin) client.get<ItemsResult>("Genres", user, "ParentId" to library.id, "IncludeItemTypes" to "MusicAlbum", "SortBy" to "SortName")
        else client.get<ItemsResult>("MusicGenres", user, "ParentId" to library.id, "SortBy" to "SortName")
    ).items.map { Genre(it.id, it.name) }

    override suspend fun search(text: String): MusicHits {
        val found = items("SearchTerm" to text, "IncludeItemTypes" to "MusicArtist,MusicAlbum,Audio", "Limit" to "80", ALBUM).items
        fun of(type: String) = found.filter { it.type == type }
        return MusicHits(of("MusicArtist").map(::artistOf), of("MusicAlbum").map(::albumOf), of("Audio").map(::songOf))
    }

    override suspend fun artist(id: String): ArtistDetail {
        val item: EmbyItem = client.get("${server.userItems}/$id")
        val albums = items("IncludeItemTypes" to "MusicAlbum", "AlbumArtistIds" to id, "SortBy" to "ProductionYear,SortName", "SortOrder" to "Descending,Ascending", ALBUM).items
        return ArtistDetail(artistOf(item), item.overview?.ifBlank { null }, albums.map(::albumOf))
    }
    override suspend fun album(id: String): AlbumDetail {
        val item: EmbyItem = client.get("${server.userItems}/$id")
        return AlbumDetail(albumOf(item), item.genres.orEmpty(), items("ParentId" to id, "IncludeItemTypes" to "Audio", "SortBy" to "ParentIndexNumber,IndexNumber,SortName").items.map(::songOf))
    }
    override suspend fun songsOf(artistId: String) = items("AlbumArtistIds" to artistId, "IncludeItemTypes" to "Audio", *sorted(MusicSort.YEAR, true)).items.map(::songOf)

    /** Those of a music library hold nothing but songs. */
    override suspend fun playlists(library: Library) = items("ParentId" to library.id, "IncludeItemTypes" to "Playlist", "SortBy" to "SortName", "Fields" to "ChildCount").items.map(::playlistOf)
    override suspend fun inPlaylist(id: String, start: Int, limit: Int) = client.get<ItemsResult>("Playlists/$id/Items", user, *paged(start, limit)).let { all -> Slice(all.items.filter { it.type == "Audio" }.map(::songOf), all.totalRecordCount) }
    override suspend fun addTo(playlist: String, songs: List<String>) { client.send("POST", "Playlists/$playlist/Items", listOf("Ids" to songs.joinToString(","), user)); server.changed() }
    override suspend fun create(name: String, songs: List<String>) {
        if (isJellyfin) client.send("POST", "Playlists", body = EmbyJson.encodeToString(NewPlaylist(name, songs, server.account.userId)))
        else client.send("POST", "Playlists", listOf("Name" to name, "MediaType" to "Audio", "Ids" to songs.joinToString(","), user))
        server.changed()
    }

    /** Emby has them as a subtitle of the song: a file beside it, which has their times, goes before what is written inside it. */
    override suspend fun lyrics(songId: String): List<LyricLine>? {
        if (isJellyfin) return try {
            client.get<JellyfinLyrics>("Audio/$songId/Lyrics").lyrics.mapNotNull { LyricLine((it.start ?: return@mapNotNull null) / TICKS_PER_MS, it.text.trim()) }.ifEmpty { null }
        } catch (_: ServerError.NotFound) { null }
        val source = client.get<EmbyItem>("${server.userItems}/$songId").mediaSources?.firstOrNull() ?: return null
        for (stream in source.mediaStreams.filter { it.type == "Subtitle" }.sortedByDescending { it.isExternal }) try {
            lyricsOf(client.send("GET", "Videos/${source.itemId ?: songId}/${source.id}/Subtitles/${stream.index}/Stream.srt"))?.let { return it }
        } catch (_: ServerError.NotFound) { }
        return null
    }

    override suspend fun stream(songId: String, formats: SoundFormats, convert: Boolean): SongStream {
        val profile = SoundProfile(
            directPlayProfiles = if (convert) emptyList() else listOf(SoundDirect(container = formats.containers.joinToString(","), audioCodec = formats.codecs.flatMap { if (it == "pcm") PCM else listOf(it) }.joinToString(","))),
        )
        val info: PlaybackInfo = client.post("Items/$songId/PlaybackInfo", EmbyJson.encodeToString(SoundRequest(server.account.userId, enableDirectPlay = !convert, enableDirectStream = !convert, deviceProfile = profile)))
        val source = info.mediaSources.firstOrNull { it.id != null } ?: throw ServerError.NotPlayable()
        val session = info.playSessionId ?: UUID.randomUUID().toString()
        // Jellyfin measures it, and says so on the song alone.
        val gain = if (isJellyfin) runCatching { client.get<EmbyItem>("${server.userItems}/$songId").normalizationGain }.getOrNull() else null
        if (source.supportsDirectPlay && !convert) {
            // Without an ending the server fails, and without "static" it sends a copy nobody can move in.
            val ending = source.container?.substringBefore(',')?.ifEmpty { null } ?: "mp3"
            return SongStream(client.streamUrl("Audio/${source.itemId ?: songId}/stream.$ending", listOf("static" to "true", "MediaSourceId" to source.id!!, "PlaySessionId" to session)), false, source.id, session, gain)
        }
        return SongStream(client.resolve(source.transcodingUrl ?: throw ServerError.NotPlayable()), true, source.id, session, gain)
    }

    private companion object {
        val ALBUM = "Fields" to "ChildCount,ProductionYear"
        val PCM = listOf("pcm_s16le", "pcm_s24le", "pcm_s32le", "pcm_f32le", "pcm_s16be", "pcm_s24be", "pcm_u8")
    }
}

@Serializable private data class NewPlaylist(val name: String, val ids: List<String>, val userId: String, val mediaType: String = "Audio")
@Serializable private data class JellyfinLyrics(val lyrics: List<JellyfinLine> = emptyList())
@Serializable private data class JellyfinLine(val text: String = "", val start: Long? = null)
@Serializable private data class SoundRequest(
    val userId: String, val maxStreamingBitrate: Long = MAX_BITRATE, val enableDirectPlay: Boolean, val enableDirectStream: Boolean, val enableTranscoding: Boolean = true, val deviceProfile: SoundProfile,
)
@Serializable private data class SoundProfile(
    val maxStreamingBitrate: Long = MAX_BITRATE, val directPlayProfiles: List<SoundDirect>, val transcodingProfiles: List<SoundCopy> = listOf(SoundCopy()), val subtitleProfiles: List<SubtitleProfile> = emptyList(),
)
@Serializable private data class SoundDirect(val type: String = "Audio", val container: String, val audioCodec: String)
@Serializable private data class SoundCopy(
    val container: String = "ts", val type: String = "Audio", val audioCodec: String = "aac", val protocol: String = "hls", val context: String = "Streaming", val maxAudioChannels: String = "2", val breakOnNonKeyFrames: Boolean = false,
)
