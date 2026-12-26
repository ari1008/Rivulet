// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.ari1008.tribune.R
import com.ari1008.tribune.cast.CastError
import com.ari1008.tribune.data.ConnectError
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.PlexError
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.live.LiveError
import com.ari1008.tribune.recording.DispatcharrError
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.subtitles.SubtitleError

/** Which item of a page the remote was on, so that coming back lands on it again. */
val LocalFocusMemory = compositionLocalOf<MutableState<String?>?> { null }

/** Takes the remote when the page opens on it: the item left last, or [first] on a page never seen. */
fun Modifier.remembersFocus(key: String, first: Boolean = false): Modifier = composed {
    val memory = LocalFocusMemory.current
    if (memory == null || !LocalMetrics.current.isTv) return@composed Modifier
    val requester = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        if (memory.value == key || (first && memory.value == null)) runCatching { requester.requestFocus() }
    }
    Modifier.focusRequester(requester).onFocusChanged { if (it.isFocused) memory.value = key }
}

/** Everything that can be pressed: with a finger, or with a remote, where the focused item grows inside a white line. */
@Composable
fun Pressable(
    onClick: () -> Unit, modifier: Modifier = Modifier, shape: Shape = RoundedCornerShape(10.dp), grows: Boolean = true,
    outlined: Boolean = true, label: String? = null, enabled: Boolean = true, stretches: Boolean = false, onLongClick: (() -> Unit)? = null,
    content: @Composable BoxScope.(focused: Boolean) -> Unit,
) {
    val touches = remember { MutableInteractionSource() }
    val focused by touches.collectIsFocusedAsState()
    val pressed by touches.collectIsPressedAsState()
    val tv = LocalMetrics.current.isTv
    val scale by animateFloatAsState(if (focused && grows && tv) 1.06f else 1f, label = "focus")
    Box(
        modifier
            .graphicsLayer { scaleX = scale; scaleY = scale; alpha = if (pressed) 0.7f else 1f }
            .then(if (focused && outlined) Modifier.border(3.dp, Color.White, shape) else Modifier)
            .clip(shape)
            .combinedClickable(touches, indication = null, enabled = enabled, role = Role.Button, onLongClick = onLongClick, onClick = onClick)
            .then(if (label != null) Modifier.semantics { contentDescription = label } else Modifier),
        propagateMinConstraints = stretches,
    ) { content(focused) }
}

/** The white button of a page, or a grey one beside it. */
@Composable
fun ActionButton(
    text: String, onClick: () -> Unit, modifier: Modifier = Modifier, icon: ImageVector? = null, main: Boolean = false, enabled: Boolean = true,
) {
    Pressable(onClick, modifier, RoundedCornerShape(12.dp), outlined = false, enabled = enabled, stretches = true) { focused ->
        val white = if (LocalMetrics.current.isTv) focused else main
        val ink = if (white) Palette.onWhite else Palette.text
        Row(
            Modifier.background(if (white) Color.White else Palette.raised).defaultMinSize(minHeight = 46.dp).padding(horizontal = 18.dp),
            Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), Alignment.CenterVertically,
        ) {
            if (icon != null) Icon(icon, null, Modifier.size(20.dp), ink)
            Text(text, color = ink.copy(alpha = if (enabled) 1f else 0.5f), style = Type.button, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
fun RoundButton(icon: ImageVector, label: String, onClick: () -> Unit, modifier: Modifier = Modifier, size: Dp = 44.dp, tint: Color = Palette.surface, ink: Color = Palette.text) {
    Pressable(onClick, modifier, CircleShape, outlined = false, label = label) { focused ->
        Box(Modifier.size(size).background(if (focused) Color.White else tint), Alignment.Center) {
            Icon(icon, null, Modifier.size(size * 0.5f), if (focused) Palette.onWhite else ink)
        }
    }
}

@Composable
fun Chip(text: String, selected: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier, icon: ImageVector? = null, onLong: (() -> Unit)? = null) {
    Pressable(onClick, modifier, CircleShape, grows = false, onLongClick = onLong) { focused ->
        // On a TV white is where the remote is, so the chosen chip is only lighter.
        val white = if (LocalMetrics.current.isTv) focused else selected
        Box(Modifier.background(if (white) Color.White else if (selected) Palette.raised else Palette.surface).defaultMinSize(minHeight = 44.dp).padding(horizontal = 18.dp), Alignment.Center) {
            val ink = if (white) Palette.onWhite else Palette.text
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                if (icon != null) Icon(icon, null, Modifier.size(18.dp), ink)
                Text(text, color = ink, style = Type.label, maxLines = 1)
            }
        }
    }
}

@Composable
fun <T> ChipRow(items: List<T>, selected: T?, name: @Composable (T) -> String, key: (T) -> String, modifier: Modifier = Modifier, onPick: (T) -> Unit) {
    // With several servers the row is long, and the one chosen may be far along it.
    val state = rememberLazyListState(items.indexOf(selected).coerceAtLeast(0))
    Shelf(modifier, state, gap = 8.dp, vertical = 0.dp) {
        items(items, key = key) { Chip(name(it), it == selected, { onPick(it) }, Modifier.remembersFocus("chip:${key(it)}")) }
    }
}

@Composable
fun Artwork(picture: Picture?, width: Dp, name: String, modifier: Modifier = Modifier, scale: ContentScale = ContentScale.Crop) {
    val pixels = with(LocalDensity.current) { width.roundToPx() }
    Box(modifier.background(Palette.surface), Alignment.Center) {
        if (picture == null) {
            Text(name, Modifier.padding(8.dp), Palette.secondary, style = Type.small, textAlign = TextAlign.Center, maxLines = 4, overflow = TextOverflow.Ellipsis)
        } else {
            // Rounded up, so that a few sizes serve every screen from the cache.
            AsyncImage(picture.sized((pixels / 160 + 1) * 160), null, Modifier.fillMaxSize(), contentScale = scale)
        }
    }
}

@Composable
fun ProgressLine(progress: Float, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().height(4.dp).background(Palette.track)) {
        Box(Modifier.fillMaxWidth(progress.coerceIn(0f, 1f)).fillMaxHeight().background(Palette.progress))
    }
}

/** A dark veil toward the bottom, so that text reads on any picture. */
fun Modifier.shadeBottom(color: Color = Palette.background, from: Float = 0.35f) = drawWithContent {
    drawContent()
    drawRect(Brush.verticalGradient(from to Color.Transparent, 1f to color))
}

fun Modifier.shadeStart(color: Color = Palette.background) = drawWithContent {
    drawContent()
    drawRect(Brush.horizontalGradient(0f to color.copy(alpha = 0.9f), 0.7f to Color.Transparent))
}

@Composable
fun SectionTitle(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier.padding(horizontal = LocalMetrics.current.margin), style = Type.section, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

/** A row of titles: wide pictures with their progress, or posters. */
@Composable
fun TitleRow(id: String, heading: String, titles: List<Title>, wide: Boolean, onOpen: (Title) -> Unit) {
    val m = LocalMetrics.current
    Column(Modifier.padding(top = 22.dp)) {
        SectionTitle(heading)
        Shelf {
            items(titles, key = { it.id }) { title ->
                val spot = Modifier.remembersFocus("$id:${title.id}")
                if (wide) WideCard(title, Modifier.width(m.wideCard), spot) { onOpen(title) } else PosterCard(title, Modifier.width(m.poster), m.poster, spot) { onOpen(title) }
            }
        }
    }
}

@Composable
fun PosterCard(title: Title, modifier: Modifier, width: Dp, spot: Modifier = Modifier, onClick: () -> Unit) {
    Pressable(onClick, modifier.aspectRatio(2f / 3f).then(spot), label = describe(title)) {
        Artwork(title.poster, width, title.headline, Modifier.fillMaxSize())
        if (title.played) SeenMark(Modifier.align(Alignment.TopEnd))
        if (title.progress > 0) ProgressLine(title.progress, Modifier.align(Alignment.BottomStart).padding(8.dp).clip(CircleShape))
    }
}

@Composable
private fun SeenMark(modifier: Modifier) {
    Box(modifier.padding(6.dp).size(20.dp).background(Color.White, CircleShape), Alignment.Center) {
        Icon(Icons.check, null, Modifier.size(14.dp), Palette.onWhite)
    }
}

@Composable
fun WideCard(title: Title, modifier: Modifier, spot: Modifier = Modifier, onClick: () -> Unit) {
    Column(modifier) {
        Pressable(onClick, Modifier.fillMaxWidth().aspectRatio(16f / 9f).then(spot), label = describe(title)) {
            Artwork(title.still ?: title.poster, LocalMetrics.current.wideCard, title.headline, Modifier.fillMaxSize())
            if (title.played) SeenMark(Modifier.align(Alignment.TopEnd))
            if (title.progress > 0) ProgressLine(title.progress, Modifier.align(Alignment.BottomStart).padding(8.dp).clip(CircleShape))
        }
        Spacer(Modifier.height(8.dp))
        Text(title.headline, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(underline(title), color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** "S2 É4, reste 18 min" */
@Composable
fun underline(title: Title): String {
    val place = if (title.kind == Kind.EPISODE) episodeCode(title) else null
    val left = if (title.positionMs > 0) stringResource(R.string.time_left, duration(title.remainingMs)) else null
    return listOfNotNull(place, left).joinToString(", ").ifEmpty { title.year?.toString().orEmpty() }
}

/** Its own name, or its number for a source that gives none. */
@Composable
fun episodeName(episode: Title): String = episode.name.ifEmpty { episode.number?.let { stringResource(R.string.episode_number, it) }.orEmpty() }

@Composable
fun episodeCode(title: Title): String? {
    val number = title.number ?: return null
    return title.seasonNumber?.let { stringResource(R.string.season_episode, it, number) } ?: stringResource(R.string.episode_number, number)
}

/** What a screen reader says for a card that is only a picture. */
@Composable
private fun describe(title: Title): String =
    listOfNotNull(title.headline, underline(title).ifEmpty { null }, stringResource(R.string.watched).takeIf { title.played }).joinToString(", ")

@Composable
fun duration(ms: Long): String {
    val minutes = ((ms + 30_000) / 60_000).toInt()
    return if (minutes < 60) stringResource(R.string.minutes, minutes.coerceAtLeast(1)) else stringResource(R.string.hours_minutes, minutes / 60, minutes % 60)
}

@Composable
fun facts(title: Title, quality: String? = null): String = listOfNotNull(
    title.year?.toString(),
    title.seasonCount?.takeIf { it > 0 }?.let { pluralStringResource(R.plurals.seasons, it, it) },
    title.runtimeMs.takeIf { it > 0 && title.kind != Kind.SERIES }?.let { duration(it) },
    title.ageRating, quality,
).joinToString(" · ")

@Composable
fun Waiting(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator(color = Palette.progress, trackColor = Palette.track) }
}

@Composable
fun Message(text: String, modifier: Modifier = Modifier, action: String? = null, onAction: () -> Unit = {}) {
    Column(modifier.fillMaxSize().padding(32.dp), Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Text(text, color = Palette.secondary, textAlign = TextAlign.Center)
        if (action != null) ActionButton(action, onAction, icon = Icons.replay, main = true)
    }
}

@Composable
fun explain(error: Throwable): String = when (error) {
    is ServerError.Unreachable -> stringResource(R.string.error_unreachable)
    is ServerError.Certificate -> stringResource(R.string.error_certificate)
    is ServerError.NotEmby -> stringResource(R.string.error_not_emby)
    is ServerError.TooOld -> stringResource(if (error.kind == ServerKind.JELLYFIN) R.string.error_too_old_jellyfin else R.string.error_too_old, error.version)
    is ServerError.NoQuickConnect -> stringResource(R.string.error_no_quick_connect)
    is ServerError.CodeExpired -> stringResource(R.string.error_code_expired)
    is ServerError.WrongPassword -> stringResource(R.string.error_password)
    is ServerError.Refused -> error.reason.ifEmpty { stringResource(R.string.error_password) }
    is ServerError.SignedOut -> stringResource(R.string.error_signed_out)
    is ServerError.NotAllowed -> stringResource(R.string.error_not_allowed)
    is ServerError.NotFound -> stringResource(R.string.error_not_found)
    is ServerError.NotPlayable -> stringResource(R.string.error_not_playable)
    is ConnectError.WrongPassword -> stringResource(R.string.error_connect_password)
    is ConnectError.Unavailable -> stringResource(R.string.error_connect_unavailable)
    is ConnectError.NoServers -> stringResource(R.string.error_connect_no_servers)
    is ConnectError.ServerUnreachable -> stringResource(R.string.error_connect_unreachable)
    is ConnectError.NotLinked -> stringResource(R.string.error_connect_not_linked)
    is PlexError.Unavailable -> stringResource(R.string.error_plex_unavailable)
    is PlexError.NoServers -> stringResource(R.string.error_plex_no_servers)
    is PlexError.ServerUnreachable -> stringResource(R.string.error_plex_unreachable)
    is PlexError.WrongPin -> stringResource(R.string.error_plex_pin)
    is LiveError.WrongLogin -> stringResource(R.string.error_live_login)
    is LiveError.Expired -> stringResource(R.string.error_live_expired)
    is LiveError.Blocked -> stringResource(R.string.error_live_blocked)
    is LiveError.NotAList -> stringResource(R.string.error_live_list)
    is LiveError.LineBusy -> stringResource(R.string.error_live_busy)
    is LiveError.Unreachable, is LiveError.Http -> stringResource(R.string.error_live_unreachable)
    is SubtitleError.Unreachable -> stringResource(R.string.online_unreachable)
    is SubtitleError.WrongAccount -> stringResource(R.string.online_wrong_account)
    is SubtitleError.DailyLimit -> stringResource(R.string.online_daily_limit)
    is SubtitleError.TooMany -> stringResource(R.string.online_too_many)
    is SubtitleError.Http -> stringResource(R.string.online_http, error.status)
    is SubtitleError.Unreadable -> stringResource(R.string.online_unreadable)
    is ServiceError.Unreachable -> stringResource(R.string.service_unreachable)
    is ServiceError.Certificate -> stringResource(R.string.error_certificate)
    is ServiceError.Explained -> stringResource(error.text, *error.details.toTypedArray())
    is ServiceError.WrongAccount -> stringResource(R.string.service_wrong_account)
    is ServiceError.Limit -> stringResource(R.string.service_limit)
    is ServiceError.Http -> stringResource(R.string.service_http, error.status)
    is ServiceError.Unreadable -> stringResource(R.string.service_unreadable)
    is DispatcharrError.Unreachable -> stringResource(R.string.dispatcharr_unreachable)
    is DispatcharrError.WrongPassword -> stringResource(R.string.dispatcharr_wrong_password)
    is DispatcharrError.KeyRefused -> stringResource(R.string.dispatcharr_key_refused)
    is DispatcharrError.NotAllowed -> stringResource(R.string.dispatcharr_not_allowed)
    is DispatcharrError.NeedsAdministrator -> stringResource(R.string.dispatcharr_administrator)
    is DispatcharrError.NoStream -> stringResource(R.string.dispatcharr_no_stream)
    is DispatcharrError.NotDispatcharr -> stringResource(R.string.dispatcharr_not_one)
    is DispatcharrError.Http -> stringResource(R.string.dispatcharr_http, error.status)
    is CastError.Unreachable -> stringResource(R.string.cast_unreachable)
    is CastError.CannotOpen -> stringResource(R.string.cast_cannot_open)
    is CastError.CannotPlay -> stringResource(R.string.cast_cannot_play)
    is CastError.UnsupportedVideo -> stringResource(R.string.cast_unsupported)
    else -> stringResource(R.string.error_other)
}
