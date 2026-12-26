// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.live.AddSource
import com.ari1008.tribune.live.NameSheet
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.PlexForm
import com.ari1008.tribune.ui.Switch
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.openedPage
import com.ari1008.tribune.ui.remembersFocus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** One person: their name and code and, for the first person alone, what this one may watch and as whom. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun PersonPage(app: TribuneApp, id: String, access: Access, navigator: Navigator) {
    val store = app.people
    val people by store.state.collectAsStateWithLifecycle()
    val viewer = people.viewers.firstOrNull { it.id == id } ?: return LaunchedEffect(Unit) { navigator.back() }
    var isNaming by remember { mutableStateOf(false) }
    // Whose code is being chosen.
    var coding by remember { mutableStateOf<String?>(null) }
    var isRemoving by remember { mutableStateOf(false) }
    val manages = access.isManager && !viewer.isFirst
    FormPage(viewer.name, navigator) {
        coding?.let { who ->
            if (who != id) Text(stringResource(R.string.people_first_code_about), color = Palette.secondary)
            Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp), Alignment.CenterHorizontally) {
                NewCodePad { store.setCode(who, it); coding = null }
                ActionButton(stringResource(R.string.cancel), { coding = null })
            }
            return@FormPage
        }
        ActionButton(stringResource(R.string.people_rename), { isNaming = true }, Modifier.remembersFocus("name", first = true), Icons.edit)

        Text(stringResource(R.string.people_code), Modifier.padding(top = 16.dp), style = Type.section)
        val hasCode = id in people.coded
        Text(stringResource(when { hasCode && people.needsCode(id) -> R.string.people_code_kept; hasCode -> R.string.people_code_on; else -> R.string.people_code_off }), color = Palette.secondary)
        // Drawn anew, so that the remote stays here when the second button goes.
        key(hasCode) { FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(if (hasCode) R.string.adult_change else R.string.people_code_choose), { coding = id }, Modifier.remembersFocus("code"), Icons.lock)
            if (hasCode && !people.needsCode(id)) ActionButton(stringResource(R.string.people_code_remove), { store.setCode(id, null) })
        } }
        if (!manages) return@FormPage

        Text(stringResource(R.string.people_child), Modifier.padding(top = 16.dp), style = Type.section)
        Text(stringResource(R.string.people_child_about), color = Palette.secondary)
        if (Viewer.FIRST !in people.coded && !viewer.isChild) {
            Text(stringResource(R.string.people_child_needs_code))
            ActionButton(stringResource(R.string.people_first_code), { coding = Viewer.FIRST }, Modifier.remembersFocus("adult"), Icons.lock)
        } else FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Chip(stringResource(R.string.people_adult), !viewer.isChild, { store.setChildAge(id, null) }, Modifier.remembersFocus("adult"))
            for (age in AgeRating.CHOICES) Chip(stringResource(R.string.people_age, age), viewer.childAge == age, { store.setChildAge(id, age) }, Modifier.remembersFocus("age$age"))
        }

        Text(stringResource(R.string.tab_live), Modifier.padding(top = 16.dp), style = Type.section)
        Switch(stringResource(R.string.people_live), stringResource(if (viewer.isChild) R.string.people_live_child else R.string.people_live_about), viewer.seesLive, Modifier.remembersFocus("live")) { store.setWatchesLive(id, it) }

        Text(stringResource(R.string.people_servers), Modifier.padding(top = 16.dp), style = Type.section)
        Text(stringResource(R.string.people_servers_about), color = Palette.secondary)
        var revision by remember { mutableStateOf(0) }
        val own = remember(revision) { app.ownAccounts(id) }
        for (home in app.homeAccounts.distinctBy { it.serverId }) {
            val theirs = own.firstOrNull { it.serverId == home.serverId }
            Text("${home.serverName} · ${theirs?.userName ?: stringResource(R.string.people_same_user, home.userName)}", style = Type.label)
            key(theirs != null) { FlowRow(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(if (theirs == null) R.string.people_own_user else R.string.people_other_user), { navigator.open(Page.OwnUser(id, home.serverId)) }, Modifier.remembersFocus("user:${home.serverId}"), Icons.person)
                if (theirs != null) ActionButton(stringResource(R.string.people_shared_user), { app.takeAccount(id, home.serverId); revision++ })
            } }
        }

        Text(stringResource(R.string.people_delete), Modifier.padding(top = 16.dp), style = Type.section)
        Text(stringResource(R.string.people_delete_about, viewer.name), color = Palette.secondary)
        val spot = Modifier.remembersFocus("delete")
        if (isRemoving) Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            ActionButton(stringResource(R.string.cancel), { isRemoving = false }, spot)
            ActionButton(stringResource(R.string.people_delete_sure), { navigator.back(); store.delete(id) }, main = true)
        } else ActionButton(stringResource(R.string.people_delete), { isRemoving = true }, spot, Icons.delete)
    }
    if (isNaming) NameSheet(stringResource(R.string.people_rename), null, viewer.name, stringResource(R.string.people_name), onClose = { isNaming = false }) { store.rename(id, it); isNaming = false }
}

/** The user someone has on one of the home's servers: their own resumes, favourites and rights. */
@Composable
fun OwnUserPage(app: TribuneApp, who: String, server: String, navigator: Navigator) {
    val home = remember { app.homeAccounts.firstOrNull { it.serverId == server } } ?: return LaunchedEffect(Unit) { navigator.back() }
    val viewer = remember { app.people.state.value.viewers.firstOrNull { it.id == who } } ?: return LaunchedEffect(Unit) { navigator.back() }
    var name by remember { mutableStateOf(viewer.name) }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var isElsewhere by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    val scope = rememberCoroutineScope()
    fun take(account: Account) { if (account.serverId == server) { app.giveAccount(who, account); navigator.back() } else isElsewhere = true }
    fun submit() {
        if (busy || name.isBlank()) return
        busy = true; error = null
        scope.launch { try { take(app.signIn.withPassword(home.serverUrl, name, password)) } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }; busy = false }
    }
    FormPage(home.serverName, navigator) {
        Text(stringResource(R.string.people_own_about, viewer.name, home.serverName), color = Palette.secondary)
        if (isElsewhere) Text(stringResource(R.string.people_own_elsewhere, home.serverName), color = Palette.progress)
        if (home.kind == ServerKind.PLEX) return@FormPage PlexForm(app, ::take)
        error?.let { Text(explain(it), color = Palette.progress) }
        Field(name, { name = it }, stringResource(R.string.field_username), KeyboardType.Text, modifier = Modifier.remembersFocus("user", first = true))
        // A child's user often has none.
        Field(password, { password = it }, stringResource(R.string.field_password), KeyboardType.Password, last = true, onDone = ::submit)
        ActionButton(stringResource(if (busy) R.string.signing_in else R.string.people_own_save), ::submit, Modifier.fillMaxWidth(), main = true, enabled = !busy && name.isNotBlank())
    }
}

/** Someone without the home's live TV adds their own. */
@Composable
fun OwnLivePage(app: TribuneApp, navigator: Navigator) {
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    LaunchedEffect(state.source) { if (state.source != null) navigator.tab(Page.Live) }
    Column(Modifier.openedPage()) {
        PageHeader(stringResource(R.string.live_own_add), navigator::back)
        if (state.opened && state.source == null) AddSource(live)
    }
}
