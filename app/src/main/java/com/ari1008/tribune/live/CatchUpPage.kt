// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.remembersFocus

/** What a channel showed and still keeps, day by day, the latest first. */
@Composable
fun CatchUpPage(app: TribuneApp, id: String, navigator: Navigator) {
    val m = LocalMetrics.current
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    val channel = remember(state.channels) { state.channels.firstOrNull { it.id == id } }
    // The lock closed while it was open.
    LaunchedEffect(state.opened, channel) { if (state.opened && state.channels.isNotEmpty() && channel == null) navigator.back() }
    val now by rememberNow()
    val programmes by produceState<List<Programme>?>(null, channel, state.guide) { if (channel != null) value = live.programmes(channel) }
    var open by remember { mutableStateOf<Programme?>(null) }
    Column(Modifier.fillMaxSize().statusBarsPadding().padding(top = 16.dp), Arrangement.spacedBy(8.dp)) {
        PageHeader(channel?.title ?: stringResource(R.string.live_catch_up), navigator::back)
        val all = programmes
        if (channel == null || all == null) return@Column Waiting()
        val kept = remember(all, now) { all.filter { channel.keeps(it, now) }.sortedByDescending { it.start }.groupBy { dayName(it.start) } }
        if (kept.isEmpty()) return@Column Text(stringResource(R.string.live_catch_up_none), Modifier.padding(horizontal = m.margin, vertical = 16.dp), Palette.secondary)
        var chosen by rememberSaveable { mutableStateOf<String?>(null) }
        val day = chosen?.takeIf { it in kept } ?: kept.keys.first()
        Shelf(gap = 8.dp, vertical = 0.dp) { kept.keys.forEach { item(it) { Chip(it, it == day, { chosen = it }, Modifier.remembersFocus("day:$it")) } } }
        PageScroll {
            LazyColumn(Modifier.fillMaxSize(), rememberLazyListState(), PaddingValues(m.margin - 8.dp, 8.dp, m.margin - 8.dp, 32.dp)) {
                itemsIndexed(kept.getValue(day), key = { _, it -> it.start }) { i, programme ->
                    Pressable({ open = programme }, Modifier.widthIn(max = 860.dp).fillMaxWidth().remembersFocus("${programme.start}", first = i == 0), RoundedCornerShape(12.dp), grows = false, outlined = false) { focused ->
                        val lit = focused && m.isTv
                        val soft = if (lit) Color(0xFF55555B) else Palette.secondary
                        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Color.Transparent).padding(8.dp, 11.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
                            Text(hour(programme.start), Modifier.width(72.dp), soft, style = Type.label)
                            Column(Modifier.weight(1f)) {
                                Text(programme.title, color = if (lit) Palette.onWhite else Palette.text, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                val about = if (programme.isOn(now)) stringResource(R.string.live_until, hour(programme.stop)) else listOfNotNull(programme.subtitle, programme.category).joinToString(" · ")
                                if (about.isNotEmpty()) Text(about, color = soft, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
            }
        }
        open?.let { p -> ProgrammeSheet(app, channel, p, onClose = { open = null }, onRecord = { open = null; navigator.open(Page.Watch(channel.id, channel.group ?: EVERY_CHANNEL)) }, onReplay = { open = null; navigator.open(Page.Play("$it")) }) { open = null; navigator.open(Page.Watch(channel.id, channel.group ?: EVERY_CHANNEL)) } }
    }
}
