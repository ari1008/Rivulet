package com.ari1008.tribune.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.gestures.BringIntoViewSpec
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** Where a page stops when the remote moves down it: a row rests under its heading, a button leaves what is above it in sight. */
@OptIn(ExperimentalFoundationApi::class)
class PageRest(private val heading: Float, private val button: Float) : BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float = when {
        size > button -> offset - heading
        offset >= containerSize / 2 && offset + size <= containerSize -> 0f
        else -> offset + size + heading / 2 - containerSize
    }
}

/** Moves a row only when it has to, and never leaves the focused card against the edge of the screen. */
@OptIn(ExperimentalFoundationApi::class)
class RowRest(private val margin: Float) : BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float = when {
        offset < margin -> offset - margin
        offset + size > containerSize - margin -> offset + size + margin - containerSize
        else -> 0f
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun PageScroll(content: @Composable () -> Unit) {
    val density = LocalDensity.current
    if (!LocalMetrics.current.isTv) return content()
    val rest = remember(density) { with(density) { PageRest(52.dp.toPx(), 64.dp.toPx()) } }
    CompositionLocalProvider(LocalBringIntoViewSpec provides rest, content = content)
}

/** A row that scrolls sideways, on the margins of the page unless what holds it has them already. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun Shelf(modifier: Modifier = Modifier, state: LazyListState = rememberLazyListState(), gap: Dp = LocalMetrics.current.gap, vertical: Dp = 10.dp, inset: Dp = LocalMetrics.current.margin, content: LazyListScope.() -> Unit) {
    val m = LocalMetrics.current
    val density = LocalDensity.current
    // On a TV a row ends at its last card: Compose would look for something on the right anywhere on the screen, and find the top bar.
    val ends = if (!m.isTv) Modifier else Modifier.focusProperties {
        onExit = { if (requestedFocusDirection == FocusDirection.Right || requestedFocusDirection == FocusDirection.Left) cancelFocusChange() }
    }.focusGroup()
    val row = @Composable { LazyRow(modifier.then(ends), state, PaddingValues(horizontal = inset, vertical = vertical), horizontalArrangement = Arrangement.spacedBy(gap), content = content) }
    if (!m.isTv) return row()
    val rest = remember(density, inset) { RowRest(with(density) { inset.toPx() }) }
    CompositionLocalProvider(LocalBringIntoViewSpec provides rest, content = row)
}
