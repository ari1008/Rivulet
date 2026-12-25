// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.photos

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items as cards
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import com.ari1008.tribune.R
import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.Library
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Photo
import com.ari1008.tribune.data.PhotoDays
import com.ari1008.tribune.data.PhotoKind
import com.ari1008.tribune.data.PhotoQuery
import com.ari1008.tribune.data.PhotoShow
import com.ari1008.tribune.data.PhotoSort
import com.ari1008.tribune.data.PhotoSource
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Slice
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.Listing
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.openedPage
import com.ari1008.tribune.ui.rememberListing
import com.ari1008.tribune.ui.rememberLoaded
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.shadeBottom
import java.time.LocalDate
import kotlinx.serialization.Serializable

/** Some photos of a server: a library, a folder, or what a memory gathers. [days] are read one after the other. */
@Serializable data class PhotoList(val library: String, val folder: String? = null, val query: PhotoQuery = PhotoQuery(), val days: List<String> = emptyList(), /** One place of the map. */ val cell: MapCell? = null)

/** How each library was last sorted, and how photos follow one another. */
class PhotoPrefs(context: Context) {
    private val saved = context.getSharedPreferences("photos", Context.MODE_PRIVATE)
    fun query(library: String): PhotoQuery = saved.getString("query:$library", null)?.let { runCatching { EmbyJson.decodeFromString<PhotoQuery>(it) }.getOrNull() } ?: PhotoQuery()
    /** Only the order and the kind: a library that opens on its favourites would look as if it had lost the rest. */
    fun keep(library: String, query: PhotoQuery) = saved.edit { putString("query:$library", EmbyJson.encodeToString(PhotoQuery(query.sort, query.ascending, query.show))) }
    var seconds: Int get() = saved.getInt("seconds", 5); set(value) = saved.edit { putInt("seconds", value) }
    var moves: Boolean get() = saved.getBoolean("moves", false); set(value) = saved.edit { putBoolean("moves", value) }
    companion object { val SECONDS = listOf(3, 5, 10, 20) }
}

private suspend fun MediaServer.read(list: PhotoList, start: Int): Slice<Photo> {
    if (list.cell == null) return photos.read(list, start)
    val here = PlacedPhotos.inside(this, list.library, list.cell).sortedByDescending { it.day }
    return Slice(if (list.query.shuffled) here.shuffled() else here, here.size)
}

private suspend fun PhotoSource.read(list: PhotoList, start: Int): Slice<Photo> {
    if (list.days.isEmpty()) return photos(list.library, list.folder, list.query, start)
    val all = list.days.flatMap { photos(list.library, null, list.query.copy(from = it, to = it), 0, 50).items }
    return Slice(all, all.size)
}

/** The same list for the grid and for the photo opened from it. */
@Composable
internal fun rememberPhotos(server: MediaServer, list: PhotoList, last: () -> Int): Listing<Photo> = rememberListing(server, "photos:$list", { it.id }, last) { server.read(list, it) }

/** A photo library, under the row that chooses among the libraries. */
@Composable
fun PhotoLibrary(server: MediaServer, library: Library, navigator: Navigator) {
    val context = LocalContext.current
    val prefs = remember { PhotoPrefs(context) }
    var query by rememberSaveable(stateSaver = Saver({ EmbyJson.encodeToString(it) }, { EmbyJson.decodeFromString<PhotoQuery>(it) })) { mutableStateOf(prefs.query(library.id)) }
    fun change(new: PhotoQuery) { query = new; prefs.keep(library.id, new) }
    val list = PhotoList(library.id, query = query)
    Column(Modifier.fillMaxSize(), Arrangement.spacedBy(10.dp)) {
        Tools(server, list, navigator, ::change)
        PhotoGrid(server, list, navigator) {
            if (query.hasFolders) Memories(server, library.id, navigator)
        }
    }
}

/** A folder, or a memory. */
@Composable
fun PhotosPage(server: MediaServer, page: Page.Photos, navigator: Navigator) {
    var query by rememberSaveable(stateSaver = Saver({ EmbyJson.encodeToString(it) }, { EmbyJson.decodeFromString<PhotoQuery>(it) })) { mutableStateOf(page.list.query) }
    val list = page.list.copy(query = query)
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(page.name.ifEmpty { stringResource(R.string.photos) }, navigator::back)
        Tools(server, list, navigator) { query = it }
        PhotoGrid(server, list, navigator)
    }
}

@Composable
private fun Tools(server: MediaServer, list: PhotoList, navigator: Navigator, onChange: (PhotoQuery) -> Unit) {
    val query = list.query
    Shelf(gap = 8.dp, vertical = 0.dp) {
        item { Chip(stringResource(R.string.photos_slideshow), false, { navigator.open(Page.PhotoView(list, slides = true)) }, Modifier.remembersFocus("slides", first = true), Icons.play) }
        item { Chip(stringResource(R.string.music_shuffle), false, { navigator.open(Page.PhotoView(list.copy(query = query.copy(shuffled = true)), slides = true)) }, icon = Icons.shuffle) }
        if (list.folder == null && list.days.isEmpty() && list.cell == null && query.hasFolders && server.photos.hasPlaces) item { Chip(stringResource(R.string.photos_on_map), false, { navigator.open(Page.PhotoMap(list.library)) }, Modifier.remembersFocus("map"), Icons.pin) }
        if (list.days.isEmpty() && list.cell == null) {
            cards(server.photos.sorts, key = { it.name }) { sort ->
                val on = query.sort == sort
                // Pressed again, it turns the order around.
                Chip(stringResource(when (sort) { PhotoSort.TAKEN -> R.string.photos_by_date; PhotoSort.ADDED -> R.string.sort_added; PhotoSort.NAME -> R.string.sort_title }), on, { onChange(if (on) query.copy(ascending = !query.ascending) else query.copy(sort = sort, ascending = sort == PhotoSort.NAME)) }, icon = if (!on) null else if (query.ascending) Icons.up else Icons.down)
            }
            cards(listOf(PhotoShow.PHOTOS to R.string.photos, PhotoShow.CLIPS to R.string.photos_clips), key = { it.first.name }) { (show, name) -> Chip(stringResource(name), query.show == show, { onChange(query.copy(show = if (query.show == show) PhotoShow.ALL else show)) }) }
            item { Chip(stringResource(R.string.music_favorites), query.favorites, { onChange(query.copy(favorites = !query.favorites)) }, icon = Icons.heart) }
        }
    }
}

@Composable
private fun PhotoGrid(server: MediaServer, list: PhotoList, navigator: Navigator, top: @Composable () -> Unit = {}) {
    val m = LocalMetrics.current
    val grid = rememberSaveable("$list", saver = LazyGridState.Saver) { LazyGridState() }
    val photos = rememberPhotos(server, list) { grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }
    val folders = rememberLoaded(server, "folders:${list.library}:${list.folder}:${list.query.hasFolders && list.days.isEmpty() && list.cell == null}") { if (list.query.hasFolders && list.days.isEmpty() && list.cell == null) server.photos.folders(list.library, list.folder) else emptyList() }
    val inside = folders.value.orEmpty()
    when {
        photos.items.isEmpty() && inside.isEmpty() -> when {
            photos.error != null -> Message(explain(photos.error!!), action = stringResource(R.string.retry), onAction = photos::retry)
            photos.total == 0 && folders.value != null -> Message(stringResource(R.string.empty_library))
            else -> Waiting()
        }
        else -> PageScroll { LazyVerticalGrid(
            GridCells.Adaptive(if (m.isPhone) 108.dp else 150.dp), Modifier.fillMaxSize(), grid, PaddingValues(m.margin, 6.dp, m.margin, 24.dp),
            verticalArrangement = Arrangement.spacedBy(if (m.isTv) 10.dp else 4.dp), horizontalArrangement = Arrangement.spacedBy(if (m.isTv) 10.dp else 4.dp),
        ) {
            item("top", { GridItemSpan(maxLineSpan) }) { top() }
            if (inside.isNotEmpty()) item("folders", { GridItemSpan(maxLineSpan) }) {
                Shelf(Modifier.padding(bottom = 10.dp), inset = 0.dp) { cards(inside, key = { it.id }) { folder -> Folder(folder) { navigator.open(Page.Photos(folder.name, PhotoList(list.library, folder.id, PhotoQuery(list.query.sort, list.query.ascending, list.query.show)))) } } }
            }
            items(photos.items, key = { it.id }) { photo ->
                Pressable({ navigator.open(Page.PhotoView(list, photo.id)) }, Modifier.fillMaxWidth().aspectRatio(1f).remembersFocus("photo:${photo.id}"), RoundedCornerShape(4.dp), label = photo.name) { Tile(photo) }
            }
        } }
    }
}

@Composable
private fun Tile(photo: Photo) = Box(Modifier.fillMaxSize()) {
    if (photo.thumb != null) Artwork(photo.thumb, 150.dp, "", Modifier.fillMaxSize()) else Box(Modifier.fillMaxSize().background(Palette.raised), Alignment.TopStart) { Text(photo.name, Modifier.padding(8.dp), Palette.secondary, style = Type.small, maxLines = 2, overflow = TextOverflow.Ellipsis) }
    if (photo.kind == PhotoKind.CLIP) Icon(Icons.play, null, Modifier.align(Alignment.Center).size(34.dp), Color.White)
    if (photo.favorite) Icon(Icons.heart, stringResource(R.string.music_favorite), Modifier.align(Alignment.BottomStart).padding(6.dp).size(16.dp), Color.White)
}

@Composable
private fun Folder(folder: Photo, onClick: () -> Unit) = Column(Modifier.width(if (LocalMetrics.current.isPhone) 130.dp else 170.dp)) {
    Pressable(onClick, Modifier.fillMaxWidth().aspectRatio(1.2f).remembersFocus("folder:${folder.id}"), RoundedCornerShape(10.dp), label = folder.name) { Cover(folder.thumb) }
    Text(folder.name, Modifier.padding(top = 6.dp), style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
    folder.count?.takeIf { it > 0 }?.let { Text(pluralStringResource(R.plurals.photos_count, it, it), color = Palette.secondary, style = Type.small) }
}
@Composable
private fun Cover(picture: Picture?) = if (picture != null) Artwork(picture, 170.dp, "", Modifier.fillMaxSize()) else Box(Modifier.fillMaxSize().background(Palette.raised), Alignment.Center) { Icon(Icons.folder, null, Modifier.size(40.dp), Palette.secondary) }

private class Memory(val key: String, val year: Int?, val name: Int, val list: PhotoList, val cover: Picture?)

/** The same day in other years, a year gone by, the favourites. */
@Composable
private fun Memories(server: MediaServer, library: String, navigator: Navigator) {
    val today = remember { LocalDate.now() }
    val memories = rememberLoaded(server, "memories:$library:$today") {
        val source = server.photos
        val years = runCatching { source.years(library) }.getOrDefault(emptyList())
        suspend fun memory(key: String, year: Int?, name: Int, list: PhotoList) = runCatching { source.read(list, 0).items.firstOrNull() }.getOrNull()?.let { Memory(key, year, name, list, it.thumb) }
        listOfNotNull(
            PhotoDays.onThisDay(today, years).takeIf { it.isNotEmpty() }?.let { days -> memory("day", null, R.string.photos_this_day, PhotoList(library, days = days.map { "$it" })) },
            PhotoDays.year(today, years)?.let { memory("year", it, R.string.photos_year, PhotoList(library, query = PhotoQuery(from = "$it-01-01", to = "$it-12-31"))) },
            memory("favorites", null, R.string.music_favorites, PhotoList(library, query = PhotoQuery(favorites = true))),
        )
    }.value.orEmpty()
    if (memories.isNotEmpty()) Shelf(Modifier.padding(bottom = 10.dp), inset = 0.dp) {
        cards(memories, key = { it.key }) { memory ->
            val name = if (memory.year != null) stringResource(memory.name, "${memory.year}") else stringResource(memory.name)
            Pressable({ navigator.open(Page.Photos(name, memory.list)) }, Modifier.width(if (LocalMetrics.current.isPhone) 210.dp else 260.dp).height(130.dp).remembersFocus("memory:${memory.key}"), RoundedCornerShape(12.dp), label = name) {
                Box(Modifier.fillMaxSize()) {
                    Box(Modifier.fillMaxSize().shadeBottom()) { Cover(memory.cover) }
                    Row(Modifier.align(Alignment.BottomStart).padding(12.dp)) { Text(name, style = Type.section, maxLines = 1) }
                }
            }
        }
    }
}
