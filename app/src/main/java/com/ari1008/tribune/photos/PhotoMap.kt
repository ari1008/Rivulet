// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.photos

import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import coil3.compose.AsyncImage
import coil3.network.NetworkHeaders
import coil3.network.httpHeaders
import coil3.request.ImageRequest
import com.ari1008.tribune.BuildConfig
import com.ari1008.tribune.R
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Photo
import com.ari1008.tribune.data.PhotoQuery
import com.ari1008.tribune.data.PhotoShow
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.openedPage
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

/** Every photo of a library that knows where it was taken. Held in memory only: places are written nowhere. */
class PlacedPhotos private constructor(private val server: MediaServer, private val library: String) {
    var photos by mutableStateOf<List<Photo>>(emptyList()); private set
    var isWhole by mutableStateOf(false); private set
    var error by mutableStateOf<Throwable?>(null); private set
    private var asked = 0

    suspend fun load() {
        error = null
        try {
            while (!isWhole) {
                val page = server.photos.photos(library, null, PhotoQuery(show = PhotoShow.PHOTOS), asked, PAGE)
                asked += page.items.size
                photos = (photos + page.items.filter { MapRules.point(it) != null }).distinctBy { it.id }
                isWhole = page.items.isEmpty() || asked >= page.total
            }
        } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
    }

    companion object {
        private const val PAGE = 500
        fun of(server: MediaServer, library: String): PlacedPhotos = server.remembered.get("map:$library") as? PlacedPhotos ?: PlacedPhotos(server, library).also { server.remembered.put("map:$library", it) }
        /** Those of one place, for its page. Read again when the app was closed in between. */
        suspend fun inside(server: MediaServer, library: String, cell: MapCell): List<Photo> {
            val all = of(server, library)
            if (!all.isWhole && all.photos.none { photo -> MapRules.point(photo)?.let { it in cell } == true }) { all.load(); all.error?.let { throw it } }
            return all.photos.filter { photo -> MapRules.point(photo)?.let { it in cell } == true }
        }
    }
}

private val VIEW = Saver<MapView?, List<Double>>({ v -> v?.let { listOf(it.center.x, it.center.y, it.zoom) } ?: emptyList() }, { if (it.size < 3) null else MapView(MapPoint(it[0], it[1]), it[2]) })

/** The photos of a library where they were taken. */
@Composable
fun PhotoMapPage(server: MediaServer, library: String, navigator: Navigator) {
    val placed = remember(server, library) { PlacedPhotos.of(server, library) }
    var tries by remember { mutableIntStateOf(0) }
    LaunchedEffect(placed, tries) { placed.load() }
    Column(Modifier.fillMaxSize().openedPage(), Arrangement.spacedBy(12.dp)) {
        PageHeader(stringResource(R.string.photos_on_map), navigator::back)
        when {
            placed.photos.isNotEmpty() -> WorldMap(placed) { spot ->
                val list = PhotoList(library, cell = spot.cell)
                navigator.open(if (spot.photos.size == 1) Page.PhotoView(list, spot.photos.first().id) else Page.Photos("", list))
            }
            placed.error != null -> Message(explain(placed.error!!), action = stringResource(R.string.retry), onAction = { tries++ })
            placed.isWhole -> Message(stringResource(R.string.photos_no_places))
            else -> Waiting()
        }
    }
}

@Composable
private fun WorldMap(placed: PlacedPhotos, onOpen: (PhotoSpot) -> Unit) = BoxWithConstraints(Modifier.fillMaxSize().clipToBounds().background(Palette.surface)) {
    val m = LocalMetrics.current
    val density = LocalDensity.current
    val focus = LocalFocusManager.current
    val width = constraints.maxWidth.toDouble(); val height = constraints.maxHeight.toDouble()
    // A tile as it comes would be too small to read on a fine screen, and blurred at its full size.
    val size = 256.0 * (density.density / 1.5).coerceAtLeast(1.0)
    /** Null until the person moves it: it then keeps showing every photo as they arrive. */
    var chosen by rememberSaveable(stateSaver = VIEW) { mutableStateOf(null) }
    val whole = remember(placed.photos, width, height) { MapRules.around(placed.photos.mapNotNull(MapRules::point), width, height, size) }
    val view = chosen ?: whole
    val now by rememberUpdatedState(view)
    val world = size * 2.0.pow(view.zoom)
    fun place(at: MapPoint) = IntOffset(((at.x - view.center.x) * world + width / 2).roundToInt(), ((at.y - view.center.y) * world + height / 2).roundToInt())

    val button = remember { FocusRequester() }
    var hasFocus by remember { mutableStateOf(false) }
    val keys = if (!m.isTv) Modifier else Modifier.onFocusChanged { hasFocus = it.hasFocus }.onPreviewKeyEvent { event ->
        val (way, x, y) = when (event.key) {
            Key.DirectionLeft -> Triple(FocusDirection.Left, -1, 0); Key.DirectionRight -> Triple(FocusDirection.Right, 1, 0)
            Key.DirectionUp -> Triple(FocusDirection.Up, 0, -1); Key.DirectionDown -> Triple(FocusDirection.Down, 0, 1)
            else -> return@onPreviewKeyEvent false
        }
        // With no photo left that way, it is the map that moves.
        if (event.type == KeyEventType.KeyDown && !focus.moveFocus(way)) chosen = now.moved(x * width / 4, y * height / 4, size)
        true
    }
    // The photo that was pressed or left behind may be gone from the screen.
    LaunchedEffect(view, m.isTv) { if (m.isTv) { delay(150); if (!hasFocus) runCatching { button.requestFocus() } } }

    Box(Modifier.fillMaxSize().then(keys)) {
        Box(Modifier.fillMaxSize()
            .pointerInput(size, width, height) {
                detectTransformGestures { middle, pan, zoom, _ ->
                    chosen = now.moved(-pan.x.toDouble(), -pan.y.toDouble(), size).zoomed(ln(zoom.toDouble()) / ln(2.0), size, middle.x - width / 2, middle.y - height / 2)
                }
            }
            .pointerInput(size, width, height) { detectTapGestures(onDoubleTap = { chosen = now.zoomed(1.0, size, it.x - width / 2, it.y - height / 2) }) }) {
            Tiles(view, world, width, height, ::place)
            val cells = size * 2.0.pow(floor(view.zoom)) / with(density) { SPOT.toPx() * 1.15 }
            val spots = remember(placed.photos, cells) { MapRules.spots(placed.photos, cells) }
            val half = with(density) { (SPOT / 2).roundToPx() }
            for (spot in spots) {
                val at = place(spot.at)
                if (at.x < -half || at.y < -half || at.x > width + half || at.y > height + half) continue
                key(spot.cell) {
                    val name = pluralStringResource(R.plurals.photos_count, spot.photos.size, spot.photos.size)
                    Pressable({ onOpen(spot) }, Modifier.offset { IntOffset(at.x - half, at.y - half) }.size(SPOT), RoundedCornerShape(10.dp), label = name) { focused ->
                        Box(Modifier.fillMaxSize().background(if (focused) Palette.progress else Palette.text).padding(2.dp).clip(RoundedCornerShape(8.dp))) { Artwork(spot.photos.first().thumb, SPOT, "", Modifier.fillMaxSize()) }
                        if (spot.photos.size > 1) Text("${spot.photos.size}", Modifier.align(Alignment.BottomEnd).padding(5.dp).background(Palette.background, CircleShape).padding(horizontal = 6.dp, vertical = 1.dp), style = Type.small)
                    }
                }
            }
        }
        Column(Modifier.align(Alignment.TopEnd).padding(m.margin, 12.dp), Arrangement.spacedBy(10.dp)) {
            RoundButton(Icons.plus, stringResource(R.string.map_closer), { chosen = now.zoomed(1.0, size) }, Modifier.focusRequester(button))
            RoundButton(Icons.minus, stringResource(R.string.map_farther), { chosen = now.zoomed(-1.0, size) })
            if (chosen != null) RoundButton(Icons.pin, stringResource(R.string.map_all), { chosen = null })
        }
        Credit(Modifier.align(Alignment.BottomEnd))
    }
}

/** Its licence asks that the map says whose it is, on the map itself. */
@Composable
private fun Credit(modifier: Modifier) {
    val context = LocalContext.current
    val words = @Composable { Text(stringResource(R.string.map_credit), Modifier.background(Palette.background.copy(alpha = 0.7f)).padding(8.dp, 4.dp), Palette.secondary, style = Type.small) }
    if (LocalMetrics.current.isTv) Box(modifier) { words() }
    else Pressable({ try { context.startActivity(Intent(Intent.ACTION_VIEW, "https://www.openstreetmap.org/copyright".toUri())) } catch (_: ActivityNotFoundException) { } }, modifier, RoundedCornerShape(topStart = 8.dp), grows = false) { words() }
}

/** The pieces of the map in view, and none other: OpenStreetMap gives them for free, on that condition. */
@Composable
private fun Tiles(view: MapView, world: Double, width: Double, height: Double, place: (MapPoint) -> IntOffset) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val level = view.zoom.roundToInt()
    val across = 1 shl level
    val left = floor((view.center.x - width / 2 / world) * across).toInt().coerceAtLeast(0); val right = floor((view.center.x + width / 2 / world) * across).toInt().coerceAtMost(across - 1)
    val top = floor((view.center.y - height / 2 / world) * across).toInt().coerceAtLeast(0); val bottom = floor((view.center.y + height / 2 / world) * across).toInt().coerceAtMost(across - 1)
    for (y in top..bottom) for (x in left..right) key(level, x, y) {
        val from = place(MapPoint(x.toDouble() / across, y.toDouble() / across)); val to = place(MapPoint((x + 1.0) / across, (y + 1.0) / across))
        val request = remember { ImageRequest.Builder(context).data("https://tile.openstreetmap.org/$level/$x/$y.png").httpHeaders(NAME).build() }
        with(density) { AsyncImage(request, null, Modifier.offset { from }.size((to.x - from.x).toDp(), (to.y - from.y).toDp()), contentScale = ContentScale.FillBounds, colorFilter = NIGHT) }
    }
}

private val SPOT = 64.dp
/** They ask every app to say its name. Nothing is said of the person nor of the photos. */
private val NAME = NetworkHeaders.Builder().set("User-Agent", "Tribune/${BuildConfig.VERSION_NAME} (Android)").build()
/** Light turned to dark, each colour keeping its hue: blue water stays blue. */
private val NIGHT = ColorFilter.colorMatrix(ColorMatrix(floatArrayOf(
    0.488f, -1.2155f, -0.1224f, 0f, 235f,
    -0.3621f, -0.3655f, -0.1224f, 0f, 235f,
    -0.3621f, -1.2155f, 0.7276f, 0f, 235f,
    0f, 0f, 0f, 1f, 0f,
)))
