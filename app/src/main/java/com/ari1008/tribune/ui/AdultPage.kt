// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.people.peopleHere
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.locks.AdultShield
import com.ari1008.tribune.locks.LockCode

/** The lock on pornography: its code, then the folders it hides. */
@Composable
fun AdultPage(app: TribuneApp, navigator: Navigator) {
    val shield by app.adults.shield.collectAsStateWithLifecycle()
    var changing by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().statusBarsPadding().imePadding().padding(top = 16.dp), Arrangement.spacedBy(12.dp)) {
        PageHeader(stringResource(R.string.adult), navigator::back)
        when {
            changing && shield.isOpen -> NewCode(R.string.adult_change, R.string.adult_create_about, R.string.adult_change_button) { app.adults.changeCode(it); changing = false }
            shield.isOpen -> OpenLock(app, shield, onChange = { changing = true }, onShut = { app.adults.shut(); navigator.back() })
            // Opened from a list or from Account: back there, now that it shows everything.
            // Whoever chooses it could shut the first person out.
            app.adults.needsCode && !peopleHere(app).isManager -> Form { Text(stringResource(R.string.adult_first_only), color = Palette.secondary) }
            app.adults.needsCode -> NewCode(R.string.adult_create, R.string.adult_create_about, R.string.adult_create_button) { app.adults.create(it) }
            else -> TypeCode(R.string.adult_about) { app.adults.open(it) }
        }
    }
}

/** The code of the folders the person shuts away: chosen with the first one, [folder], then typed to see them. */
@Composable
fun FolderCodePage(app: TribuneApp, folder: String?, navigator: Navigator) {
    val lock = app.folderLock
    val state by lock.state.collectAsStateWithLifecycle()
    var changing by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().statusBarsPadding().imePadding().padding(top = 16.dp), Arrangement.spacedBy(12.dp)) {
        PageHeader(folder ?: stringResource(R.string.live_locked_folders), navigator::back)
        when {
            folder != null && lock.needsCode -> NewCode(R.string.adult_create, R.string.live_folder_code_about, R.string.live_lock_folder) { if (lock.lock(folder, it)) navigator.back() }
            state.folders.isEmpty() -> Text(stringResource(R.string.live_no_locked_folder), Modifier.padding(horizontal = LocalMetrics.current.margin).widthIn(max = 480.dp), Palette.secondary)
            changing && state.isOpen -> NewCode(R.string.adult_change, R.string.live_folder_code_about, R.string.adult_change_button) { lock.changeCode(it); changing = false }
            !state.isOpen -> TypeCode(R.string.live_folder_code_type) { lock.open(it) }
            else -> Form {
                Text(stringResource(R.string.live_locked_folders_about), color = Palette.secondary)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    ActionButton(stringResource(R.string.adult_lock_now), { lock.shut(); navigator.back() }, Modifier.remembersFocus("shut", first = true), Icons.lock, main = true)
                    ActionButton(stringResource(R.string.adult_change), { changing = true })
                }
                for (name in state.folders.sorted()) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                    Text(name, Modifier.weight(1f), style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    ActionButton(stringResource(R.string.live_unlock_folder), { lock.unlock(name) })
                }
            }
        }
    }
}

@Composable
private fun Form(content: @Composable () -> Unit) {
    Column(Modifier.padding(horizontal = LocalMetrics.current.margin).widthIn(max = 480.dp), Arrangement.spacedBy(10.dp)) { content() }
}

private fun digits(text: String) = text.filter { it in '0'..'9' }.take(8)

@Composable
private fun NewCode(heading: Int, about: Int, button: Int, onChosen: (String) -> Unit) = Form {
    var code by remember { mutableStateOf("") }
    var again by remember { mutableStateOf("") }
    val differ = again.length >= code.length && again.isNotEmpty() && again != code
    fun submit() { if (LockCode.isValid(code) && code == again) onChosen(code) }
    Text(stringResource(heading), style = Type.section)
    Text(stringResource(about), color = Palette.secondary)
    Field(code, { code = digits(it) }, stringResource(R.string.adult_code), KeyboardType.NumberPassword, modifier = Modifier.remembersFocus("code", first = true))
    Field(again, { again = digits(it) }, stringResource(R.string.adult_code_again), KeyboardType.NumberPassword, last = true, onDone = ::submit)
    ActionButton(stringResource(button), ::submit, Modifier.fillMaxWidth(), main = true, enabled = LockCode.isValid(code) && code == again)
    if (differ) Text(stringResource(R.string.adult_codes_differ), color = Palette.progress)
}

@Composable
private fun TypeCode(about: Int, onOpen: (String) -> LockCode.Attempt) = Form {
    var code by remember { mutableStateOf("") }
    var answer by remember { mutableStateOf<LockCode.Attempt?>(null) }
    fun submit() { if (code.isNotEmpty()) { answer = onOpen(code); code = "" } }
    Text(stringResource(about), color = Palette.secondary)
    Field(code, { code = digits(it) }, stringResource(R.string.adult_code), KeyboardType.NumberPassword, modifier = Modifier.remembersFocus("code", first = true), last = true, onDone = ::submit)
    ActionButton(stringResource(R.string.adult_open_button), ::submit, Modifier.fillMaxWidth(), main = true, enabled = LockCode.isValid(code))
    when (val a = answer) {
        LockCode.Attempt.Wrong -> Text(stringResource(R.string.adult_wrong), color = Palette.progress)
        is LockCode.Attempt.TooSoon -> Text(stringResource(R.string.adult_wait, ((a.until - System.currentTimeMillis()) / 1000).coerceAtLeast(1).toInt()), color = Palette.progress)
        else -> Unit
    }
}

@Composable
private fun OpenLock(app: TribuneApp, shield: AdultShield, onChange: () -> Unit, onShut: () -> Unit) {
    val m = LocalMetrics.current
    val live by app.live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { app.live.open() }
    // Those it hides first. The order is the one the page opened with: a line must not move under the finger that checks it.
    val folders by produceState(emptyList<String>(), live.groups) {
        val all = live.groups + app.films.folders(false).map { it.name } + app.films.folders(true).map { it.name }
        value = all.distinct().sortedBy { if (it in shield.folders) 0 else 1 }
    }
    PageScroll {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = m.margin - 8.dp, vertical = 8.dp)) {
            item("top") {
                Column(Modifier.padding(horizontal = 8.dp).padding(bottom = 14.dp).widthIn(max = 620.dp), Arrangement.spacedBy(12.dp)) {
                    Text(stringResource(R.string.adult_open_about), color = Palette.secondary)
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        ActionButton(stringResource(R.string.adult_lock_now), onShut, Modifier.remembersFocus("shut", first = true), Icons.lock, main = true)
                        ActionButton(stringResource(R.string.adult_change), onChange, Modifier.remembersFocus("change"))
                    }
                }
            }
            items(folders, key = { it }) { name ->
                val hidden = name in shield.folders
                Pressable({ app.adults.choose(name, !hidden) }, Modifier.fillMaxWidth().semantics { selected = hidden }, grows = false) {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                        Box(Modifier.size(20.dp)) { if (hidden) Icon(Icons.check, null, tint = Palette.text) }
                        Text(name, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}
