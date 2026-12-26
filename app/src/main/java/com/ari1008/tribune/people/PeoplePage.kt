// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Page
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.NameSheet
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus

private val COLORS = listOf(0xFF2F6FED, 0xFFE07A1F, 0xFF2E9E5B, 0xFFD6437F, 0xFF8A4FD6, 0xFF1D8F97, 0xFFD13B3B, 0xFF4C55C4).map { Color(it) }

/** A person's initial, in a color of their own, the same at every launch. */
@Composable
fun ViewerBadge(viewer: Viewer, size: Dp = 34.dp) {
    val color = COLORS[if (viewer.isFirst) 0 else 1 + Math.floorMod(viewer.id.fold(0) { sum, c -> sum * 31 + c.code }, COLORS.size - 1)]
    Box(Modifier.size(size).background(color, CircleShape), Alignment.Center) { Text(viewer.name.take(1).uppercase(), color = Color.White, style = Type.label) }
}

/** Who shares the app. Only the first person comes here. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun PeoplePage(app: TribuneApp, navigator: Navigator) {
    val store = app.people
    val people by store.state.collectAsStateWithLifecycle()
    val askAfter by store.askAfter.collectAsStateWithLifecycle()
    var isAdding by remember { mutableStateOf(false) }
    // Until they choose another: the name their server has.
    val me = app.homeAccounts.firstOrNull()?.userName?.ifBlank { null } ?: stringResource(R.string.people_me)
    FormPage(stringResource(R.string.people), navigator) {
        Text(stringResource(R.string.people_about), color = Palette.secondary)
        if (people.isOpenToChildren) Text(stringResource(R.string.people_open_to_children), color = Palette.progress)
        for (viewer in people.viewers) PersonLine(viewer, role(viewer), Modifier.remembersFocus(viewer.id, first = viewer.isFirst)) { navigator.open(Page.PersonSettings(viewer.id)) }
        ActionButton(stringResource(R.string.people_add), { isAdding = true }, Modifier.remembersFocus("add", first = people.viewers.isEmpty()), Icons.plus)
        if (people.isShared) {
            Text(stringResource(R.string.people_ask), Modifier.padding(top = 16.dp), style = Type.section)
            Text(stringResource(R.string.people_ask_about), color = Palette.secondary)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (time in PeopleStore.ASK_CHOICES) Chip(
                    when { time == null -> stringResource(R.string.people_ask_never); time == 0L -> stringResource(R.string.people_ask_always); time < 60_000 -> stringResource(R.string.people_ask_seconds, (time / 1000).toInt()); else -> stringResource(R.string.people_ask_minutes, (time / 60_000).toInt()) },
                    time == askAfter, { store.askAfter(time) }, Modifier.remembersFocus("ask$time"),
                )
            }
        }
    }
    if (isAdding) NameSheet(stringResource(R.string.people_add), null, "", stringResource(R.string.people_name), onClose = { isAdding = false }) { name -> isAdding = false; store.add(name, me)?.let { navigator.open(Page.PersonSettings(it)) } }
}

/** What someone is at home, in a few words. */
@Composable
private fun role(viewer: Viewer): String {
    val live = stringResource(R.string.people_has_live)
    return when {
        viewer.isFirst -> stringResource(R.string.people_role_first)
        viewer.isChild -> listOfNotNull(stringResource(R.string.people_role_child, viewer.childAge ?: 0), live.takeIf { viewer.seesLive }).joinToString(" · ")
        else -> listOfNotNull(stringResource(R.string.people_role_member), live.takeIf { viewer.seesLive }).joinToString(" · ")
    }
}

@Composable
private fun PersonLine(viewer: Viewer, about: String, modifier: Modifier, onClick: () -> Unit) {
    Pressable(onClick, modifier.fillMaxWidth(), RoundedCornerShape(14.dp), grows = false) { focused ->
        val lit = focused && LocalMetrics.current.isTv
        Row(Modifier.fillMaxWidth().background(if (lit) Color.White else Palette.surface).padding(12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            ViewerBadge(viewer, 40.dp)
            Column(Modifier.weight(1f)) {
                Text(viewer.name, color = if (lit) Palette.onWhite else Palette.text, style = Type.label)
                Text(about, color = if (lit) Color(0xFF55555B) else Palette.secondary, style = Type.small)
            }
            Icon(Icons.chevron, null, Modifier.size(20.dp), if (lit) Palette.onWhite else Palette.secondary)
        }
    }
}
