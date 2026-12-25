// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.music

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as cells
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Album
import com.ari1008.tribune.data.Artist
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.MusicFilter
import com.ari1008.tribune.data.MusicHits
import com.ari1008.tribune.data.MusicSort
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Playlist
import com.ari1008.tribune.data.Slice
import com.ari1008.tribune.data.Song
import com.ari1008.tribune.data.all
import com.ari1008.tribune.data.asTitle
import com.ari1008.tribune.downloads.DownloadState
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.ListingFrame
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.duration
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.openedPage
import com.ari1008.tribune.ui.rememberDownload
import com.ari1008.tribune.ui.rememberListing
import com.ari1008.tribune.ui.rememberLoaded
import com.ari1008.tribune.ui.remembersFocus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private enum class Shown(val title: Int, val sorts: List<MusicSort>) {
    ALBUMS(R.string.music_albums, listOf(MusicSort.TITLE, MusicSort.ARTIST, MusicSort.YEAR, MusicSort.ADDED)),
    ARTISTS(R.string.music_artists, listOf(MusicSort.TITLE, MusicSort.ADDED)),
    PLAYLISTS(R.string.music_playlists, emptyList()),
    SONGS(R.string.music_songs, listOf(MusicSort.TITLE, MusicSort.ARTIST, MusicSort.ALBUM, MusicSort.ADDED, MusicSort.PLAYED)),
    GENRES(R.string.music_genres, emptyList()),
}
private fun name(sort: MusicSort) = when (sort) {
    MusicSort.TITLE -> R.string.sort_title
    MusicSort.ARTIST -> R.string.music_by_artist
    MusicSort.ALBUM -> R.string.music_by_album
    MusicSort.YEAR -> R.string.music_by_year
    MusicSort.ADDED -> R.string.sort_added
    MusicSort.PLAYED -> R.string.music_by_plays
    MusicSort.RANDOM -> R.string.music_shuffle
}

/** A music library, under the row that chooses among the libraries. */
@Composable
fun MusicLibrary(app: TribuneApp, server: MediaServer, library: Library, navigator: Navigator) {
    var shown by rememberSaveable { mutableStateOf(Shown.ALBUMS) }
    var sort by rememberSaveable(shown) { mutableStateOf(MusicSort.TITLE) }
    var favorites by rememberSaveable { mutableStateOf(false) }
    val filter = MusicFilter(sort, favorites = favorites)
    val key = "music:${library.id}:$shown:$sort:$favorites"
    Column(Modifier.fillMaxSize(), Arrangement.spacedBy(10.dp)) {
        Shelf(gap = 8.dp, vertical = 0.dp) {
            item { Chip(stringResource(R.string.tab_search), false, { navigator.open(Page.MusicSearch) }, Modifier.remembersFocus("music:search"), Icons.search) }
            items(Shown.entries, key = { it.name }) { Chip(stringResource(it.title), it == shown, { shown = it }, Modifier.remembersFocus("music:$it")) }
        }
        if (shown.sorts.isNotEmpty()) Shelf(gap = 8.dp, vertical = 0.dp) {
            items(shown.sorts, key = { it.name }) { Chip(stringResource(name(it)), it == sort, { sort = it }) }
            item { Chip(stringResource(R.string.music_favorites), favorites, { favorites = !favorites }, icon = Icons.heart) }
        }
        when (shown) {
            Shown.ALBUMS -> AlbumGrid(server, key, navigator) { server.music.albums(library, filter, it) }
            Shown.ARTISTS -> ArtistGrid(server, key, navigator) { server.music.artists(library, filter, it) }
            Shown.PLAYLISTS -> {
                val lists = rememberLoaded(server, key) { server.music.playlists(library) }
                LoadedGrid(lists.value, lists.error, lists::retry, { it.id }) { PlaylistCard(it, navigator) }
            }
            Shown.SONGS -> SongListing(app, server, key, navigator, whole = { shuffled -> if (shuffled) server.music.songs(library, filter.copy(sort = MusicSort.RANDOM), 0, 500).items else all { server.music.songs(library, filter, it, 200) } }) { server.music.songs(library, filter, it) }
            Shown.GENRES -> {
                val genres = rememberLoaded(server, key) { server.music.genres(library) }
                val list = genres.value
                if (list == null || list.isEmpty()) LoadedGrid(list, genres.error, genres::retry, { it.id }) { }
                else PageScroll { LazyVerticalGrid(GridCells.Adaptive(if (LocalMetrics.current.isPhone) 150.dp else 190.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(LocalMetrics.current.margin, 6.dp, LocalMetrics.current.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(10.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    cells(list, key = { it.id }) { genre -> ActionButton(genre.name, { navigator.open(Page.MusicGenre(library.id, genre.id, genre.name)) }, Modifier.fillMaxWidth().remembersFocus("genre:${genre.id}")) }
                } }
            }
        }
    }
}

@Composable
private fun <T : Any> LoadedGrid(items: List<T>?, error: Throwable?, onRetry: () -> Unit, name: (T) -> String, card: @Composable (T) -> Unit) = when {
    items != null && items.isEmpty() -> Message(stringResource(R.string.empty_library))
    items != null -> Covers(items, name, rememberSaveable(saver = LazyGridState.Saver) { LazyGridState() }, card)
    error != null -> Message(explain(error), action = stringResource(R.string.retry), onAction = onRetry)
    else -> Waiting()
}

@Composable
private fun <T : Any> Covers(items: List<T>, name: (T) -> String, state: LazyGridState, card: @Composable (T) -> Unit) {
    val m = LocalMetrics.current
    PageScroll { LazyVerticalGrid(
        GridCells.Adaptive(if (m.isPhone) 104.dp else m.poster), Modifier.fillMaxSize(), state,
        PaddingValues(m.margin, 6.dp, m.margin, 24.dp), verticalArrangement = Arrangement.spacedBy(m.gap + 4.dp), horizontalArrangement = Arrangement.spacedBy(m.gap),
    ) { cells(items, key = name) { card(it) } } }
}

@Composable
private fun <T : Any> CoverListing(server: MediaServer, key: String, name: (T) -> String, load: suspend (Int) -> Slice<T>, card: @Composable (T) -> Unit) {
    val grid = rememberSaveable(key, saver = LazyGridState.Saver) { LazyGridState() }
    val listing = rememberListing(server, key, name, { grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }, load)
    ListingFrame(listing) { Covers(listing.items, name, grid, card) }
}
@Composable
private fun AlbumGrid(server: MediaServer, key: String, navigator: Navigator, load: suspend (Int) -> Slice<Album>) = CoverListing(server, key, { it.id }, load) { AlbumCard(it, navigator) }
@Composable
private fun ArtistGrid(server: MediaServer, key: String, navigator: Navigator, load: suspend (Int) -> Slice<Artist>) = CoverListing(server, key, { it.id }, load) { ArtistCard(it, navigator) }

@Composable
private fun AlbumCard(album: Album, navigator: Navigator, modifier: Modifier = Modifier, about: String? = album.artist) =
    CoverCard(album.name, about, album.picture, modifier, spot = Modifier.remembersFocus("album:${album.id}")) { navigator.open(Page.Album(album.id)) }
@Composable
private fun ArtistCard(artist: Artist, navigator: Navigator, modifier: Modifier = Modifier) =
    CoverCard(artist.name, null, artist.picture, modifier, isRound = true, spot = Modifier.remembersFocus("artist:${artist.id}"), icon = Icons.person) { navigator.open(Page.Artist(artist.id)) }
@Composable
private fun PlaylistCard(list: Playlist, navigator: Navigator, modifier: Modifier = Modifier) =
    CoverCard(list.name, songCount(list.songs), list.picture, modifier, spot = Modifier.remembersFocus("list:${list.id}")) { navigator.open(Page.MusicList(list.id, list.name)) }

@Composable
private fun songCount(count: Int) = pluralStringResource(R.plurals.music_count, count, count)

/** Plays everything there is, in the order of the page or in none. What is asked for may take many pages. */
@Composable
private fun PlayAll(app: TribuneApp, modifier: Modifier = Modifier, songs: suspend (shuffled: Boolean) -> List<Song>) {
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    fun play(shuffled: Boolean) {
        if (busy) return
        busy = true; error = null
        scope.launch {
            try { app.music.play(songs(shuffled), shuffled = shuffled) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
            busy = false
        }
    }
    Column(modifier, Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            val size = if (LocalMetrics.current.isPhone) Modifier.weight(1f) else Modifier
            ActionButton(stringResource(R.string.play), { play(false) }, size.remembersFocus("play", first = true), Icons.play, main = true, enabled = !busy)
            ActionButton(stringResource(R.string.music_shuffle), { play(true) }, size.remembersFocus("shuffle"), Icons.shuffle, enabled = !busy)
        }
        error?.let { Text(explain(it), color = Palette.secondary, style = Type.small) }
    }
}

/** Songs read page after page. [whole] gives them all: drawn by the server when shuffled, as the first songs of a large library are not all of it. */
@Composable
private fun SongListing(app: TribuneApp, server: MediaServer, key: String, navigator: Navigator, whole: suspend (shuffled: Boolean) -> List<Song>, load: suspend (Int) -> Slice<Song>) {
    val m = LocalMetrics.current
    val list = rememberSaveable(key, saver = LazyListState.Saver) { LazyListState() }
    val listing = rememberListing(server, key, { it.id }, { list.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }, load)
    ListingFrame(listing) {
        PageScroll { LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(m.margin, 6.dp, m.margin, 24.dp)) {
            item("play") {
                PlayAll(app, Modifier.padding(bottom = 10.dp), whole)
            }
            itemsIndexed(listing.items, key = { _, song -> song.id }) { i, song -> SongLine(app, song, navigator, spot = Modifier.remembersFocus("song:${song.id}")) { app.music.play(listing.items, i) } }
        } }
    }
}

@Composable
fun MusicGenrePage(server: MediaServer, page: Page.MusicGenre, navigator: Navigator) {
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(page.name, navigator::back)
        AlbumGrid(server, "music:genre:${page.id}", navigator) { server.music.albums(Library(page.library, "", Kind.MUSIC), MusicFilter(genre = page.id), it) }
    }
}

@Composable
fun PlaylistPage(app: TribuneApp, server: MediaServer, page: Page.MusicList, navigator: Navigator) {
    val songs = suspend { all { server.music.inPlaylist(page.id, it, 200) } }
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(page.name, navigator::back)
        Gather(app, page.id, songs)
        SongListing(app, server, "music:list:${page.id}", navigator, whole = { songs() }) { server.music.inPlaylist(page.id, it) }
    }
}

/** What can be done with many songs at once. */
@Composable
private fun Gather(app: TribuneApp, near: String, songs: suspend () -> List<Song>) {
    val scope = rememberCoroutineScope()
    val add = rememberDownload(app)
    var toList by remember { mutableStateOf(false) }
    val isTv = LocalMetrics.current.isTv
    fun with(what: (List<Song>) -> Unit) { scope.launch { runCatching { songs() }.onSuccess(what) } }
    Shelf(Modifier, gap = 8.dp, vertical = 0.dp) {
        item { Chip(stringResource(R.string.music_play_next), false, { with { app.music.add(it, next = true) } }, icon = Icons.next) }
        item { Chip(stringResource(R.string.music_play_last), false, { with { app.music.add(it, next = false) } }, icon = Icons.list) }
        item { Chip(stringResource(R.string.music_to_playlist), false, { toList = true }, icon = Icons.plus) }
        if (!isTv) item { Chip(stringResource(R.string.download), false, { with { all -> add(all.map(Song::asTitle), null) } }, icon = Icons.download) }
    }
    if (toList) PlaylistSheet(app, near, songs) { toList = false }
}

/** The top of an album's or an artist's page: the picture beside the words, or above them on a phone. */
@Composable
private fun Head(name: String, about: List<String>, picture: Picture?, isRound: Boolean, onAbout: (() -> Unit)? = null, below: @Composable () -> Unit) {
    val m = LocalMetrics.current
    val shape = if (isRound) CircleShape else RoundedCornerShape(12.dp)
    val words = @Composable { centered: Boolean ->
        val align = if (centered) TextAlign.Center else TextAlign.Start
        Text(name, style = if (m.isPhone) Type.page else Type.hero, maxLines = 3, overflow = TextOverflow.Ellipsis, textAlign = align)
        about.forEachIndexed { i, line ->
            if (line.isNotEmpty()) if (i == 0 && onAbout != null) Pressable(onAbout, grows = false) { Text(line, Modifier.padding(horizontal = 4.dp, vertical = 2.dp), style = Type.section, textAlign = align) } else Text(line, color = Palette.secondary, style = Type.label, textAlign = align)
        }
    }
    if (m.isPhone) Column(Modifier.fillMaxWidth().padding(horizontal = m.margin), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
        Cover(picture, Modifier.size(220.dp).clip(shape), if (isRound) Icons.person else Icons.note)
        words(true)
        below()
    } else Row(Modifier.padding(horizontal = m.margin), Arrangement.spacedBy(28.dp), Alignment.CenterVertically) {
        Cover(picture, Modifier.size(if (m.isTv) 210.dp else 240.dp).clip(shape), if (isRound) Icons.person else Icons.note)
        Column(Modifier.weight(1f), Arrangement.spacedBy(8.dp)) { words(false); below() }
    }
}

/** Shown at once, put back if the server refuses. */
@Composable
private fun Like(server: MediaServer, id: String, isLiked: Boolean) {
    val scope = rememberCoroutineScope()
    var on by remember(id, isLiked) { mutableStateOf(isLiked) }
    Chip(stringResource(if (on) R.string.music_favorite else R.string.music_like), on, { on = !on; scope.launch { runCatching { server.setFavorite(id, on) }.onFailure { on = isLiked } } }, icon = Icons.heart)
}

@Composable
fun AlbumPage(app: TribuneApp, server: MediaServer, id: String, navigator: Navigator) {
    val m = LocalMetrics.current
    val loaded = rememberLoaded(server, "album:$id") { server.music.album(id) }
    val detail = loaded.value
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        if (!m.isTv) Row(Modifier.padding(horizontal = m.margin)) { RoundButton(Icons.back, stringResource(R.string.back), navigator::back) }
        if (detail == null) { if (loaded.error != null) Message(explain(loaded.error!!), action = stringResource(R.string.retry), onAction = loaded::retry) else Waiting(); return@Column }
        val album = detail.album
        val songs = detail.songs
        val downloads by app.downloads.all.collectAsStateWithLifecycle()
        val ids = remember(songs) { songs.mapTo(HashSet()) { it.id } }
        val kept = downloads.filter { it.title.id in ids && it.owner == server.of(id).owner }
        val add = rememberDownload(app)
        var toList by remember { mutableStateOf(false) }
        val discs = songs.mapNotNull { it.disc }.distinct().size
        PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 28.dp)) {
            item("head") {
                Head(
                    album.name, listOf(album.artist.orEmpty(), listOfNotNull(album.year?.toString(), detail.genres.take(2).joinToString(", ").ifEmpty { null }, songCount(songs.size), duration(songs.sumOf { it.durationMs })).joinToString(" · ")),
                    album.picture ?: songs.firstOrNull()?.picture, isRound = false, onAbout = album.artistId?.let { { navigator.open(Page.Artist(it)) } },
                ) { PlayAll(app, if (m.isPhone) Modifier.fillMaxWidth() else Modifier) { songs } }
            }
            item("chips") {
                Shelf(Modifier.padding(vertical = 14.dp), gap = 8.dp, vertical = 0.dp) {
                    item { Like(server, album.id, album.favorite) }
                    item { Chip(stringResource(R.string.music_play_next), false, { app.music.add(songs, next = true) }, icon = Icons.next) }
                    item { Chip(stringResource(R.string.music_play_last), false, { app.music.add(songs, next = false) }, icon = Icons.list) }
                    item { Chip(stringResource(R.string.music_to_playlist), false, { toList = true }, icon = Icons.plus) }
                    if (!m.isTv) item {
                        val done = kept.count { it.state == DownloadState.DONE }
                        when {
                            kept.isEmpty() -> Chip(stringResource(R.string.download), false, { add(songs.map(Song::asTitle), null) }, icon = Icons.download)
                            done == songs.size -> Chip(stringResource(R.string.downloaded), false, { navigator.open(Page.Downloads) }, icon = Icons.downloaded)
                            // What is missing is asked for again.
                            else -> Chip("$done / ${songs.size}", false, { if (kept.size < songs.size) add(songs.filter { s -> kept.none { it.title.id == s.id } }.map(Song::asTitle), null) else navigator.open(Page.Downloads) }, icon = Icons.download)
                        }
                    }
                }
            }
            itemsIndexed(songs, key = { _, song -> song.id }) { i, song ->
                Column(Modifier.padding(horizontal = m.margin)) {
                    if (discs > 1 && (i == 0 || songs[i - 1].disc != song.disc)) Text(stringResource(R.string.music_disc, song.disc ?: 1), Modifier.padding(top = 14.dp, bottom = 4.dp), style = Type.section)
                    SongLine(app, song, navigator, number = song.number?.toString() ?: "·", hidesArtist = album.artist, spot = Modifier.remembersFocus("song:${song.id}")) { app.music.play(songs, i) }
                }
            }
        } }
        if (toList) PlaylistSheet(app, id, { songs }) { toList = false }
    }
}

@Composable
fun ArtistPage(app: TribuneApp, server: MediaServer, id: String, navigator: Navigator) {
    val m = LocalMetrics.current
    val loaded = rememberLoaded(server, "artist:$id") { server.music.artist(id) }
    val detail = loaded.value
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        if (!m.isTv) Row(Modifier.padding(horizontal = m.margin)) { RoundButton(Icons.back, stringResource(R.string.back), navigator::back) }
        if (detail == null) { if (loaded.error != null) Message(explain(loaded.error!!), action = stringResource(R.string.retry), onAction = loaded::retry) else Waiting(); return@Column }
        PageScroll { LazyVerticalGrid(
            GridCells.Adaptive(if (m.isPhone) 104.dp else m.poster), Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 0.dp, m.margin, 28.dp),
            verticalArrangement = Arrangement.spacedBy(m.gap + 4.dp), horizontalArrangement = Arrangement.spacedBy(m.gap),
        ) {
            item("head", { GridItemSpan(maxLineSpan) }) {
                Column(Modifier.padding(bottom = 6.dp), Arrangement.spacedBy(14.dp), if (m.isPhone) Alignment.CenterHorizontally else Alignment.Start) {
                    Head(detail.artist.name, listOf(pluralStringResource(R.plurals.music_albums_count, detail.albums.size, detail.albums.size)), detail.artist.picture, isRound = true) {
                        PlayAll(app, if (m.isPhone) Modifier.fillMaxWidth() else Modifier) { server.music.songsOf(id) }
                        Like(server, id, detail.artist.favorite)
                    }
                    detail.about?.let { text ->
                        var whole by rememberSaveable { mutableStateOf(false) }
                        Pressable({ whole = !whole }, Modifier.fillMaxWidth(), grows = false) { Text(text, Modifier.padding(4.dp), Palette.secondary, maxLines = if (whole) Int.MAX_VALUE else 3, overflow = TextOverflow.Ellipsis) }
                    }
                }
            }
            cells(detail.albums, key = { it.id }) { AlbumCard(it, navigator, about = it.year?.toString()) }
        } }
    }
}

@Composable
fun MusicSearchPage(app: TribuneApp, server: MediaServer, navigator: Navigator) {
    val m = LocalMetrics.current
    var text by rememberSaveable { mutableStateOf("") }
    var hits by remember { mutableStateOf<MusicHits?>(null) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    LaunchedEffect(text) {
        val asked = text.trim()
        error = null
        if (asked.length < 2) { hits = null; return@LaunchedEffect }
        // Not one request per letter.
        delay(300)
        try { hits = server.music.search(asked) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
    }
    Column(Modifier.fillMaxSize().openedPage().imePadding(), Arrangement.spacedBy(12.dp)) {
        PageHeader(stringResource(R.string.music), navigator::back)
        Field(text, { text = it }, stringResource(R.string.music_search_hint), KeyboardType.Text, modifier = Modifier.padding(horizontal = m.margin).remembersFocus("field", first = true), last = true)
        val found = hits
        when {
            error != null -> Message(explain(error!!))
            text.trim().length < 2 -> Unit
            found == null -> Waiting()
            found.isEmpty -> Message(stringResource(R.string.nothing_found, text.trim()))
            else -> PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
                if (found.artists.isNotEmpty()) item("artists") { Column { SectionTitle(stringResource(R.string.music_artists)); Shelf { items(found.artists, key = { it.id }) { ArtistCard(it, navigator, Modifier.width(if (m.isPhone) 104.dp else m.poster)) } } } }
                if (found.albums.isNotEmpty()) item("albums") { Column { SectionTitle(stringResource(R.string.music_albums)); Shelf { items(found.albums, key = { it.id }) { AlbumCard(it, navigator, Modifier.width(if (m.isPhone) 104.dp else m.poster)) } } } }
                if (found.songs.isNotEmpty()) item("songs") { SectionTitle(stringResource(R.string.music_songs), Modifier.padding(top = 6.dp, bottom = 6.dp)) }
                itemsIndexed(found.songs, key = { _, song -> "song:${song.id}" }) { i, song -> Column(Modifier.padding(horizontal = m.margin)) { SongLine(app, song, navigator, spot = Modifier.remembersFocus("song:${song.id}")) { app.music.play(found.songs, i) } } }
            } }
        }
    }
}
