// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.locks.LockCode
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.SignInForms
import com.ari1008.tribune.ui.Type

/** "Who's watching?": takes the whole screen, and nothing of the app shows behind it. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun WhoPage(app: TribuneApp) {
    val store = app.people
    val people by store.state.collectAsStateWithLifecycle()
    val question by store.question.collectAsStateWithLifecycle()
    var chosen by remember { mutableStateOf<Viewer?>(null) }
    var isProving by remember { mutableStateOf(false) }
    val canLeave = question == PeopleStore.Question.OFFERED
    BackHandler(canLeave || chosen != null) { if (isProving) isProving = false else if (chosen != null) chosen = null else store.cancel() }
    Box(Modifier.fillMaxSize().safeDrawingPadding().imePadding(), Alignment.Center) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(24.dp), Arrangement.spacedBy(22.dp), Alignment.CenterHorizontally) {
            val viewer = chosen
            when {
                viewer == null -> {
                    Text(stringResource(R.string.people_who), style = Type.hero, textAlign = TextAlign.Center)
                    val here = remember { FocusRequester() }
                    LaunchedEffect(Unit) { runCatching { here.requestFocus() } }
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterHorizontally), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                        for (one in people.viewers) Face(one, people.codeHolder(one.id) != null, if (one.id == people.activeId) Modifier.focusRequester(here) else Modifier) {
                            if (people.codeHolder(one.id) == null) store.enter(one.id) else chosen = one
                        }
                    }
                    if (canLeave) ActionButton(stringResource(R.string.cancel), store::cancel)
                }
                isProving -> Prove(app) { isProving = false }
                else -> key(viewer.id) { TypeCode(app, people, viewer, onForgot = { isProving = true }) { chosen = null } }
            }
        }
    }
}

@Composable
private fun Face(viewer: Viewer, isLocked: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val isTv = LocalMetrics.current.isTv
    Pressable(onClick, modifier.width(112.dp), RoundedCornerShape(18.dp)) {
        Column(Modifier.fillMaxWidth().padding(vertical = 12.dp, horizontal = 6.dp), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
            ViewerBadge(viewer, if (isTv) 72.dp else 80.dp)
            Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
                if (isLocked) Icon(Icons.lock, stringResource(R.string.people_code_needed), Modifier.size(14.dp), Palette.secondary)
                Text(viewer.name, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun TypeCode(app: TribuneApp, people: People, viewer: Viewer, onForgot: () -> Unit, onBack: () -> Unit) {
    val holder = people.viewers.firstOrNull { it.id == people.codeHolder(viewer.id) }
    // The first person's code was taken away meanwhile.
    if (holder == null) return LaunchedEffect(Unit) { onBack() }
    var attempt by remember { mutableStateOf<LockCode.Attempt?>(null) }
    ViewerBadge(viewer, 64.dp)
    Text(if (holder.id == viewer.id) stringResource(R.string.people_code_of, viewer.name) else stringResource(R.string.people_code_first, holder.name, viewer.name), Modifier.widthIn(max = 420.dp), style = Type.section, textAlign = TextAlign.Center)
    CodePad(explain(attempt)) { attempt = app.people.enter(viewer.id, it) }
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        ActionButton(stringResource(R.string.back), onBack)
        if (holder.isFirst && app.homeAccounts.isNotEmpty()) ActionButton(stringResource(R.string.people_code_forgot), onForgot)
    }
}

/** The first person forgot their code: signing in again to one of the home's servers takes it away. */
@Composable
private fun Prove(app: TribuneApp, onDone: () -> Unit) {
    var isOther by remember { mutableStateOf(false) }
    Text(stringResource(R.string.people_code_forgot), style = Type.section)
    Text(stringResource(R.string.people_code_forgot_about, app.homeAccounts.joinToString(", ") { "${it.userName} · ${it.serverName}" }), Modifier.widthIn(max = 460.dp), Palette.secondary, textAlign = TextAlign.Center)
    ActionButton(stringResource(R.string.cancel), onDone)
    if (isOther) Text(stringResource(R.string.people_code_forgot_other), Modifier.widthIn(max = 460.dp), Palette.progress, textAlign = TextAlign.Center)
    SignInForms(app, needsPassword = true) { account -> if (app.provedFirst(account)) onDone() else isOther = true }
}
