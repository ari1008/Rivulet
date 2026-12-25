// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.photos

import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import coil3.SingletonImageLoader
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import com.ari1008.tribune.R
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Photo
import com.ari1008.tribune.data.PhotoDetails
import com.ari1008.tribune.data.PhotoKind
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.player.WholeScreen
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.explain
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The next photo of a slideshow, clips passed over. Around to the first at the end, unless more are still to come. */
internal fun nextSlide(photos: List<Photo>, from: Int): Int? = (1..photos.size).map { (from + it) % photos.size }.firstOrNull { photos[it].kind == PhotoKind.PHOTO && it != from }

private enum class PhotoAsk { NOTHING, INFO, SLIDES }

/** One photo over the whole screen, and the others beside it. */
@Composable
fun PhotoViewPage(server: MediaServer, page: Page.PhotoView, navigator: Navigator) {
    val isTv = LocalMetrics.current.isTv
    var at by rememberSaveable { mutableIntStateOf(-1) }
    val photos = rememberPhotos(server, page.list) { at.coerceAtLeast(0) }
    val all = photos.items
    if (all.isEmpty()) return Box(Modifier.fillMaxSize().safeDrawingPadding()) {
        when { photos.error != null -> Message(explain(photos.error!!), action = stringResource(R.string.retry), onAction = photos::retry); photos.total == 0 -> Message(stringResource(R.string.empty_library)); else -> Waiting() }
    }
    if (at !in all.indices) at = all.indexOfFirst { it.id == page.id }.coerceAtLeast(0)
    val photo = all[at]
    val context = LocalContext.current
    val prefs = remember { PhotoPrefs(context) }
    var seconds by remember { mutableIntStateOf(prefs.seconds) }
    var moves by remember { mutableStateOf(prefs.moves) }
    var slides by rememberSaveable { mutableStateOf(page.slides) }
    var bars by rememberSaveable { mutableStateOf(!page.slides && !isTv) }
    var asking by remember { mutableStateOf(PhotoAsk.NOTHING) }
    val scope = rememberCoroutineScope()
    val pager = rememberPagerState(at) { all.size }
    val picture = remember { FocusRequester() }
    val buttons = remember { FocusRequester() }
    // As wide as the longest side: the same picture serves when the phone is turned.
    val window = LocalWindowInfo.current.containerSize
    val width = (maxOf(window.width, window.height) / 640 + 1) * 640

    WholeScreen(turns = false, awake = slides)
    LaunchedEffect(pager.currentPage) { if (!slides) at = pager.currentPage }
    LaunchedEffect(slides) { if (!slides) pager.scrollToPage(at) }
    LaunchedEffect(slides, at, seconds, asking) {
        if (!slides || asking != PhotoAsk.NOTHING) return@LaunchedEffect
        val next = nextSlide(photos.items, at) ?: return@LaunchedEffect
        photos.items[next].full?.let { SingletonImageLoader.get(context).enqueue(ImageRequest.Builder(context).data(it.sized(width)).build()) }
        delay(if (photo.kind == PhotoKind.PHOTO) seconds * 1000L else 300L)
        at = nextSlide(photos.items, at) ?: at
    }
    LaunchedEffect(bars) { if (isTv) runCatching { (if (bars) buttons else picture).requestFocus() } }

    fun go(by: Int) { val to = at + by; if (to in photos.items.indices) { at = to; if (!slides) scope.launch { pager.animateScrollToPage(to) } } }
    fun like() {
        val liked = photo.copy(favorite = !photo.favorite)
        photos.replace(liked)
        scope.launch { try { server.setFavorite(photo.id, liked.favorite) } catch (e: CancellationException) { throw e } catch (_: Exception) { photos.replace(photo) } }
    }
    BackHandler(isTv && bars) { bars = false }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        Box(Modifier.fillMaxSize().focusRequester(picture).onKeyEvent { event ->
            if (event.type != KeyEventType.KeyDown) return@onKeyEvent event.key == Key.DirectionCenter || event.key == Key.Enter
            when (event.key) {
                Key.DirectionLeft -> go(-1); Key.DirectionRight -> go(1)
                Key.DirectionCenter, Key.Enter -> if (photo.kind == PhotoKind.CLIP) navigator.open(Page.Play(photo.id)) else bars = true
                Key.DirectionDown, Key.DirectionUp -> bars = true
                Key.MediaPlayPause, Key.MediaPlay, Key.MediaPause -> slides = !slides
                else -> return@onKeyEvent false
            }
            true
        }.focusable(isTv && !bars)) {
            if (slides) Crossfade(photo, Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { bars = !bars } }, tween(900), "slide") { Slide(it, width, if (moves) seconds else 0) }
            else HorizontalPager(pager, Modifier.fillMaxSize(), key = { all[it].id }, pageSpacing = 16.dp) { i ->
                val one = all[i]
                Box(Modifier.fillMaxSize(), Alignment.Center) {
                    Zoomable(one, width, isHere = i == pager.currentPage) { bars = !bars }
                    if (one.kind == PhotoKind.CLIP) RoundButton(Icons.play, stringResource(R.string.play), { navigator.open(Page.Play(one.id)) }, size = 72.dp)
                }
            }
        }
        AnimatedVisibility(bars, Modifier.align(Alignment.TopCenter), fadeIn(), fadeOut()) {
            Row(Modifier.fillMaxWidth().background(Color(0x99000000)).safeDrawingPadding().padding(12.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                if (!isTv) RoundButton(Icons.close, stringResource(R.string.photos_close), navigator::back)
                Column(Modifier.weight(1f)) {
                    Text(photo.day?.let { long(LocalConfiguration.current.locales[0]).format(it) } ?: photo.name, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text("${at + 1} / ${maxOf(photos.total, all.size)}", color = Palette.secondary, style = Type.small)
                }
                RoundButton(if (slides) Icons.pause else Icons.play, stringResource(if (slides) R.string.photos_stop else R.string.photos_slideshow), { slides = !slides; if (slides) bars = false }, Modifier.focusRequester(buttons))
                RoundButton(Icons.clock, stringResource(R.string.photos_pace), { asking = PhotoAsk.SLIDES })
                RoundButton(Icons.heart, stringResource(if (photo.favorite) R.string.music_unlike else R.string.music_like), ::like, ink = if (photo.favorite) Palette.progress else Palette.text)
                RoundButton(Icons.info, stringResource(R.string.photos_info), { asking = PhotoAsk.INFO })
            }
        }
    }
    when (asking) {
        PhotoAsk.INFO -> InfoSheet(server, photo) { asking = PhotoAsk.NOTHING }
        PhotoAsk.SLIDES -> SheetFrame(stringResource(R.string.photos_slideshow), null, { asking = PhotoAsk.NOTHING }) { first ->
            PhotoPrefs.SECONDS.forEachIndexed { i, s -> SheetLine(stringResource(R.string.photos_seconds, s), Icons.clock, if (i == 0) Modifier.focusRequester(first) else Modifier, isOn = s == seconds) { seconds = s; prefs.seconds = s } }
            SheetLine(stringResource(R.string.photos_moves), Icons.photo, isOn = moves) { moves = !moves; prefs.moves = moves }
        }
        PhotoAsk.NOTHING -> Unit
    }
}

private fun long(locale: Locale) = DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(locale)

/** The small picture of the grid stands in while the large one comes. */
@Composable
private fun Sharp(photo: Photo, width: Int, modifier: Modifier) = Box(modifier, Alignment.Center) {
    if (photo.thumb != null) AsyncImage(photo.thumb.sized(480), null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
    if (photo.full != null) AsyncImage(photo.full.sized(width), photo.name, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
    else Text(photo.name, color = Palette.secondary, modifier = Modifier.padding(top = 120.dp))
}

/** Slowly nearer for [seconds], or still. */
@Composable
private fun Slide(photo: Photo, width: Int, seconds: Int) {
    val scale = remember { Animatable(1f) }
    LaunchedEffect(seconds) { if (seconds > 0) scale.animateTo(1.14f, tween((seconds + 1) * 1000, easing = LinearEasing)) else scale.snapTo(1f) }
    Sharp(photo, width, Modifier.fillMaxSize().graphicsLayer { scaleX = scale.value; scaleY = scale.value })
}

/** Two fingers or two taps bring it nearer. At its own size, the finger turns the pages instead. */
@Composable
private fun Zoomable(photo: Photo, width: Int, isHere: Boolean, onTap: () -> Unit) {
    var scale by remember { mutableFloatStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    LaunchedEffect(isHere) { if (!isHere) { scale = 1f; offset = Offset.Zero } }
    Sharp(photo, width, Modifier.fillMaxSize().pointerInput(Unit) {
        detectTapGestures(onDoubleTap = { point ->
            if (scale > 1f) { scale = 1f; offset = Offset.Zero } else { scale = 2.5f; offset = (Offset(size.width / 2f, size.height / 2f) - point) * 1.5f }
        }) { onTap() }
    }.pointerInput(Unit) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false)
            do {
                val event = awaitPointerEvent()
                if (event.changes.count { it.pressed } > 1 || scale > 1f) {
                    scale = (scale * event.calculateZoom()).coerceIn(1f, 6f)
                    val room = Offset(size.width * (scale - 1) / 2, size.height * (scale - 1) / 2)
                    val moved = offset + event.calculatePan()
                    offset = Offset(moved.x.coerceIn(-room.x, room.x), moved.y.coerceIn(-room.y, room.y))
                    event.changes.forEach { if (it.positionChanged()) it.consume() }
                }
            } while (event.changes.any { it.pressed })
        }
    }.graphicsLayer { scaleX = scale; scaleY = scale; translationX = offset.x; translationY = offset.y })
}

@Composable
private fun InfoSheet(server: MediaServer, photo: Photo, onClose: () -> Unit) {
    val context = LocalContext.current
    val locale = LocalConfiguration.current.locales[0]
    var details by remember(photo.id) { mutableStateOf(photo.details) }
    LaunchedEffect(photo.id) { runCatching { server.photos.details(photo) }.onSuccess { details = it } }
    SheetFrame(taken(details, locale) ?: photo.name, null, onClose) { first ->
        Column(Modifier.padding(horizontal = 8.dp, vertical = 6.dp), Arrangement.spacedBy(8.dp)) {
            for (line in listOfNotNull(details.camera, details.lens, details.settings, details.size, details.file ?: photo.name)) Text(line, color = Palette.secondary, style = Type.label)
        }
        val latitude = details.latitude; val longitude = details.longitude
        if (latitude != null && longitude != null && !LocalMetrics.current.isTv) SheetLine(stringResource(R.string.photos_map), Icons.next) {
            val point = String.format(Locale.ROOT, "%.5f,%.5f", latitude, longitude)
            try { context.startActivity(Intent(Intent.ACTION_VIEW, "geo:$point?q=$point".toUri())) } catch (_: ActivityNotFoundException) { }
        }
        SheetLine(stringResource(R.string.photos_close), Icons.close, Modifier.focusRequester(first), onClick = onClose)
    }
}
private fun taken(details: PhotoDetails, locale: Locale): String? = details.takenAt?.let {
    (if (details.hasTime) DateTimeFormatter.ofLocalizedDateTime(FormatStyle.LONG, FormatStyle.SHORT).withLocale(locale) else long(locale)).format(it)
}
