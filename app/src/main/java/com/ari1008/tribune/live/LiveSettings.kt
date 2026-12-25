// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Switch
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.remembersFocus
import java.util.Locale

/** How channels play, which guides are read, and which folders. */
@Composable
fun LiveSettingsPage(app: TribuneApp, navigator: Navigator) {
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    var name by remember { mutableStateOf("") }
    // Not saved by the system: it can hold a password.
    var address by remember { mutableStateOf("") }
    val choices = state.choices
    fun add() {
        val guide = BackupGuide.of(name, address) ?: return
        live.changeBackups(state.backups.filterNot { it.key == guide.key } + guide)
        name = ""; address = ""
    }
    PageScroll {
        Column(Modifier.fillMaxSize().statusBarsPadding().imePadding().verticalScroll(rememberScrollState()).padding(top = 16.dp, bottom = 32.dp), Arrangement.spacedBy(12.dp)) {
            PageHeader(stringResource(R.string.live_settings), navigator::back)
            Column(Modifier.padding(horizontal = LocalMetrics.current.margin).widthIn(max = 620.dp), Arrangement.spacedBy(10.dp)) {
                ActionButton(stringResource(R.string.live_choose_folders), { navigator.open(Page.LiveFolders) }, Modifier.remembersFocus("folders", first = true), Icons.folder)
                Text(stringResource(R.string.live_choose_folders_about), color = Palette.secondary, style = Type.small)
                Switch(stringResource(R.string.live_switches), stringResource(R.string.live_switches_about), choices.switches) { on -> live.choose { it.copy(switches = on) } }

                Text(stringResource(R.string.live_guides), Modifier.padding(top = 14.dp), style = Type.section)
                Switch(stringResource(R.string.live_free_guides), stringResource(R.string.live_free_guides_about), choices.freeGuides) { on -> live.choose { it.copy(freeGuides = on) } }
                if (choices.freeGuides) Switch(stringResource(R.string.live_free_first), stringResource(R.string.live_free_first_about), choices.freeFirst) { on -> live.choose { it.copy(freeFirst = on) } }

                Text(stringResource(R.string.live_backups), Modifier.padding(top = 14.dp), style = Type.section)
                Text(stringResource(R.string.live_backups_about), color = Palette.secondary, style = Type.small)
                for (guide in state.backups) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(guide.name, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (guide.key in state.failedGuides) Text(stringResource(R.string.live_guide_failed), color = Palette.progress, style = Type.small)
                    }
                    RoundButton(Icons.delete, stringResource(R.string.remove), { live.changeBackups(state.backups - guide) }, size = 40.dp)
                }
                Field(address, { address = it }, stringResource(R.string.live_backup_address), KeyboardType.Uri)
                Field(name, { name = it }, stringResource(R.string.live_backup_name), KeyboardType.Text, last = true, onDone = ::add)
                ActionButton(stringResource(R.string.live_add_button), ::add, Modifier.fillMaxWidth(), enabled = address.isNotBlank())
                if (state.reading == Reading.GUIDE) Text(stringResource(R.string.live_reading_guide), color = Palette.secondary, style = Type.small)
            }
        }
    }
}

/** The countries and folders of the subscription worth reading. */
@Composable
fun LiveFoldersPage(app: TribuneApp, navigator: Navigator) {
    val m = LocalMetrics.current
    val live = app.live
    val state by live.state.collectAsStateWithLifecycle()
    val shield by app.adults.shield.collectAsStateWithLifecycle()
    val locked by app.folderLock.state.collectAsStateWithLifecycle()
    LaunchedEffect(Unit) { live.open() }
    // Applied in one go: each reading asks the provider for its whole list.
    var choice by remember(state.opened) { mutableStateOf(state.choices.folders) }
    val locale: Locale = LocalConfiguration.current.locales[0]
    val folders = remember(state.tallies, shield, locked) { state.tallies.filter { it.name !in locked.hidden && !shield.hides(listOf(it.name), it.adult * 2 > it.channels) } }
    val countries = remember(folders) {
        val home = CountryLineup.homeCountries(locale)
        folders.groupBy { ChannelName.countryOfFolder(it.name) }.mapNotNull { (code, of) -> code?.let { Country(it, emptyList()) to of.sumOf(FolderTally::channels) } }
            .sortedWith(compareBy({ home.indexOf(it.first.code).let { i -> if (i < 0) 99 else i } }, { -it.second }))
    }
    val read = if (choice.readsAll) state.tallies.sumOf { it.channels } else state.tallies.filter { choice.reads(it.name) }.sumOf { it.channels }
    Column(Modifier.fillMaxSize().statusBarsPadding().padding(top = 16.dp), Arrangement.spacedBy(8.dp)) {
        PageHeader(stringResource(R.string.live_choose_folders), navigator::back)
        PageScroll {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 8.dp, m.margin, 32.dp)) {
                item("top") {
                    Column(Modifier.widthIn(max = 620.dp).padding(bottom = 10.dp), Arrangement.spacedBy(10.dp)) {
                        Switch(stringResource(R.string.live_choose_folders_on), stringResource(R.string.live_choose_folders_note), choice.isOn, Modifier.remembersFocus("some", first = true)) { choice = choice.copy(isOn = it) }
                        ActionButton(stringResource(R.string.live_apply_folders, read), { live.choose { it.copy(folders = choice) }; live.refresh(); navigator.back() }, Modifier.remembersFocus("apply"), main = true, enabled = choice.effective != state.choices.folders.effective && state.reading == Reading.NOTHING)
                        if (state.tallies.isEmpty()) Text(stringResource(R.string.live_folders_unknown), color = Palette.secondary)
                    }
                }
                if (choice.isOn) {
                    if (countries.isNotEmpty()) item("countries") { Text(stringResource(R.string.live_countries), Modifier.padding(vertical = 8.dp), style = Type.section) }
                    items(countries, key = { "c:${it.first.key}" }) { (country, count) ->
                        val isRead = country.key in choice.countries
                        Check("${country.flag} ${country.name(locale)}", count, isRead) { choice = choice.withCountry(country.key, !isRead) }
                    }
                    item("folders") { Text(stringResource(R.string.live_folders), Modifier.padding(top = 16.dp, bottom = 8.dp), style = Type.section) }
                    items(folders, key = { "f:${it.name}" }) { folder ->
                        val isRead = choice.reads(folder.name)
                        Check(folder.name, folder.channels, isRead) { choice = choice.withFolder(folder.name, !isRead) }
                    }
                }
            }
        }
    }
}

@Composable
private fun Check(name: String, count: Int, isOn: Boolean, onClick: () -> Unit) {
    Pressable(onClick, Modifier.widthIn(max = 620.dp).fillMaxWidth().semantics { selected = isOn }, grows = false) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Box(Modifier.size(20.dp)) { if (isOn) Icon(Icons.check, null, tint = Palette.text) }
            Text(name, Modifier.weight(1f), style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text("$count", color = Palette.secondary, style = Type.small)
        }
    }
}
