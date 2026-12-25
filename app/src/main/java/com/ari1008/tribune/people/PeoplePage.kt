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
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.NameSheet
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus

private val COLORS = listOf(0xFF2F6FED, 0xFFE07A1F, 0xFF2E9E5B, 0xFFD6437F, 0xFF8A4FD6, 0xFF1D8F97, 0xFFD13B3B, 0xFF4C55C4).map { Color(it) }

/** A person's initial, in a color of their own, the same at every launch. */
@Composable
fun ViewerBadge(viewer: Viewer, size: Dp = 34.dp) {
    val color = COLORS[if (viewer.isFirst) 0 else 1 + Math.floorMod(viewer.id.fold(0) { sum, c -> sum * 31 + c.code }, COLORS.size - 1)]
    Box(Modifier.size(size).background(color, CircleShape), Alignment.Center) { Text(viewer.name.take(1).uppercase(), color = Color.White, style = Type.label) }
}

/** Who shares the app, and who is using it now. */
@Composable
fun PeoplePage(app: TribuneApp, navigator: Navigator) {
    val store = app.people
    val people by store.state.collectAsStateWithLifecycle()
    var isAdding by remember { mutableStateOf(false) }
    var chosen by remember { mutableStateOf<Viewer?>(null) }
    val me = stringResource(R.string.people_me)
    FormPage(stringResource(R.string.people), navigator) {
        Text(stringResource(R.string.people_about), color = Palette.secondary)
        for (viewer in people.viewers) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            val isHere = viewer.id == people.activeId
            Pressable({ store.use(viewer.id) }, Modifier.weight(1f).remembersFocus(viewer.id, first = isHere), RoundedCornerShape(14.dp), grows = false) { focused ->
                val ink = if (focused) Palette.onWhite else Palette.text
                Row(Modifier.fillMaxWidth().background(if (focused) Color.White else Palette.surface).padding(12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                    ViewerBadge(viewer)
                    Text(viewer.name, Modifier.weight(1f), ink, style = Type.label)
                    if (isHere) Icon(Icons.check, stringResource(R.string.people_here), Modifier.size(20.dp), ink)
                }
            }
            RoundButton(Icons.edit, stringResource(R.string.people_edit, viewer.name), { chosen = viewer })
        }
        ActionButton(stringResource(R.string.people_add), { isAdding = true }, Modifier.remembersFocus("add", first = people.viewers.isEmpty()), Icons.plus)
    }
    if (isAdding) NameSheet(stringResource(R.string.people_add), null, "", stringResource(R.string.people_name), onClose = { isAdding = false }) { isAdding = false; store.add(it, me) }
    chosen?.let { viewer -> EditSheet(store, viewer) { chosen = null } }
}

@Composable
private fun EditSheet(store: PeopleStore, viewer: Viewer, onClose: () -> Unit) {
    var isNaming by remember { mutableStateOf(viewer.isFirst) }
    var isSure by remember { mutableStateOf(false) }
    if (isNaming) return NameSheet(stringResource(R.string.people_rename), null, viewer.name, stringResource(R.string.people_name), onClose = onClose) { store.rename(viewer.id, it); onClose() }
    SheetFrame(viewer.name, if (isSure) stringResource(R.string.people_delete_about, viewer.name) else null, onClose) { first ->
        SheetLine(stringResource(R.string.people_rename), Icons.edit, Modifier.focusRequester(first)) { isNaming = true }
        SheetLine(stringResource(if (isSure) R.string.people_delete_sure else R.string.people_delete), Icons.delete) { if (isSure) { store.delete(viewer.id); onClose() } else isSure = true }
    }
}
