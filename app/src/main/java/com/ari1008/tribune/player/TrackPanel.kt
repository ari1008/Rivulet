// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.intl.Locale as ComposeLocale
import androidx.compose.ui.unit.dp
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.subtitles.Languages
import com.ari1008.tribune.subtitles.RankedSubtitle
import com.ari1008.tribune.subtitles.SubtitleError
import com.ari1008.tribune.subtitles.SubtitleFile
import com.ari1008.tribune.subtitles.SubtitleSearch
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.explain
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.util.Locale

private enum class Pane { TRACKS, ONLINE, LANGUAGES }
private const val DELAY_STEP_MS = 100L

/** The sound and the subtitles of what plays, and the subtitles found elsewhere. */
@Composable
internal fun TrackPanel(app: TribuneApp, playback: TitlePlayback, onClose: () -> Unit) {
    var pane by remember { mutableStateOf(Pane.TRACKS) }
    BackHandler { pane = when (pane) { Pane.TRACKS -> return@BackHandler onClose(); Pane.ONLINE -> Pane.TRACKS; Pane.LANGUAGES -> Pane.ONLINE } }
    Box(Modifier.fillMaxSize().background(Color(0x66000000)).pointerInput(Unit) { detectTapGestures { onClose() } }, Alignment.CenterEnd) {
        Box(Modifier.width(380.dp).fillMaxHeight().background(Palette.surface).pointerInput(Unit) { detectTapGestures { } }.safeDrawingPadding().padding(horizontal = 16.dp)) {
            val search = playback.search
            when {
                pane == Pane.TRACKS || search == null -> Tracks(playback) { pane = Pane.ONLINE }
                pane == Pane.ONLINE -> Online(search, onLanguage = { pane = Pane.LANGUAGES }) { pane = Pane.TRACKS }
                else -> LanguageList(search) { app.subtitles.languages = search.languages; pane = Pane.ONLINE }
            }
        }
    }
}

/** The first thing of a pane takes the focus: on a TV nothing else says where one is. */
@Composable
private fun firstFocus(): Modifier {
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { withFrameNanos { }; runCatching { first.requestFocus() } }
    return Modifier.focusRequester(first)
}

@Composable
private fun Tracks(playback: TitlePlayback, onSearch: () -> Unit) {
    val first = firstFocus()
    val beside = playback.beside
    val tv = LocalMetrics.current.isTv
    LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        item { Text(stringResource(R.string.audio), Modifier.padding(start = 8.dp, top = 20.dp, bottom = 8.dp), style = Type.section) }
        items(playback.audioTracks.size) { i ->
            val track = playback.audioTracks[i]
            Choice(name(track), track.index == playback.audioIndex, if (i == 0) first else Modifier) { playback.chooseAudio(track.index) }
        }
        item { Text(stringResource(R.string.subtitles), Modifier.padding(start = 8.dp, top = 20.dp, bottom = 8.dp), style = Type.section) }
        item { Choice(stringResource(R.string.subtitles_off), playback.subtitleIndex == null && beside.chosen == null, if (playback.audioTracks.isEmpty()) first else Modifier) { playback.pickSubtitle(null) } }
        items(playback.subtitles.size) { i ->
            val track = playback.subtitles[i]
            Choice(name(track), track.index == playback.subtitleIndex) { playback.pickSubtitle(track.index) }
        }
        items(beside.files, { it.id }) { file ->
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                val about = file.language?.takeIf { file.isAdded }?.let(Languages::display)
                Choice(file.name ?: file.language?.let { Languages.display(Languages.alpha2(it) ?: it) } ?: stringResource(R.string.subtitles), file.id == beside.chosen, Modifier.weight(1f), about) { playback.pickBeside(file.id) }
                if (file.isAdded) RoundButton(Icons.delete, stringResource(R.string.online_remove, file.name.orEmpty()), { playback.removeSubtitle(file.id) })
            }
        }
        if (beside.failed) item { Problem(stringResource(R.string.online_unreadable)) }
        if (playback.search != null) item { Entry(Icons.search, stringResource(R.string.online_find), onSearch) }
        if (!tv && playback.search != null) item { FilePicker(playback) }
        if (playback.subtitleIndex != null || beside.chosen != null) item { Delay(playback) }
        item { Box(Modifier.padding(bottom = 20.dp)) }
    }
}

@Composable
private fun Delay(playback: TitlePlayback) {
    val ms = playback.beside.delayMs
    Column(Modifier.padding(start = 8.dp, top = 20.dp)) {
        Text(stringResource(R.string.subtitle_delay), style = Type.section)
        Row(Modifier.padding(top = 10.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            RoundButton(Icons.minus, stringResource(R.string.subtitle_earlier), { playback.delaySubtitles(ms - DELAY_STEP_MS) })
            val shown = if (ms == 0L) "0" else String.format(Locale.forLanguageTag(ComposeLocale.current.toLanguageTag()), "%+.1f", ms / 1000.0)
            Text(stringResource(R.string.subtitle_seconds, shown), Modifier.width(72.dp), textAlign = TextAlign.Center, style = Type.label)
            RoundButton(Icons.plus, stringResource(R.string.subtitle_later), { playback.delaySubtitles(ms + DELAY_STEP_MS) })
            if (ms != 0L) RoundButton(Icons.replay, stringResource(R.string.subtitle_seconds, "0"), { playback.delaySubtitles(0) })
        }
    }
}

/** A subtitle of this device. Not on a TV, which has nothing to pick a file with. */
@Composable
private fun FilePicker(playback: TitlePlayback) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<SubtitleError?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { picked ->
        if (picked.isEmpty()) return@rememberLauncherForActivityResult
        scope.launch {
            error = null
            try {
                val query = playback.subtitleQuery(emptyList())
                val file = withContext(Dispatchers.IO) { SubtitleFile.read(picked.take(20).map { read(context, it) }, null, query) }
                playback.addSubtitle(file, file.name.substringBeforeLast('.'), Languages.inFileName(file.name))
            } catch (e: SubtitleError) { error = e }
        }
    }
    Column {
        Entry(Icons.folder, stringResource(R.string.online_file)) {
            scope.launch {
                // Playing, it would shrink into a corner over the list of files.
                playback.player.pause()
                delay(150)
                runCatching { picker.launch(arrayOf("*/*")) }
            }
        }
        error?.let { Problem(explain(it)) }
    }
}

private fun read(context: Context, uri: Uri): SubtitleFile.Raw = try {
    val name = context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
    val bytes = context.contentResolver.openInputStream(uri)?.use { input ->
        val out = java.io.ByteArrayOutputStream()
        val part = ByteArray(16 * 1024)
        while (true) {
            val n = input.read(part)
            if (n < 0) break
            out.write(part, 0, n)
            // A film picked by mistake is not read to its end.
            if (out.size() > SubtitleFile.MAX_BYTES) throw SubtitleError.Unreadable()
        }
        out.toByteArray()
    }
    SubtitleFile.Raw(name.orEmpty(), bytes ?: throw SubtitleError.Unreadable())
} catch (_: IOException) { throw SubtitleError.Unreadable() } catch (_: SecurityException) { throw SubtitleError.Unreadable() }

@Composable
private fun Online(search: SubtitleSearch, onLanguage: () -> Unit, onDone: () -> Unit) {
    LaunchedEffect(Unit) { search.start() }
    val first = firstFocus()
    LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        item {
            Row(Modifier.padding(top = 16.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                RoundButton(Icons.back, stringResource(R.string.back), onDone, first)
                Text(stringResource(R.string.online_find), style = Type.section)
            }
        }
        item { Entry(Icons.subtitles, Languages.display(search.languages.first()), onLanguage) }
        if (search.isSearching) item {
            Row(Modifier.padding(12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                CircularProgressIndicator(Modifier.size(22.dp), Palette.progress, strokeWidth = 2.dp)
                Text(stringResource(R.string.online_searching), color = Palette.secondary)
            }
        }
        if (search.isDone) {
            val here = search.results.any { it.subtitle.language == search.languages.first() }
            if (here) item {
                val again = search.results.any { it.id == search.last }
                ActionButton(stringResource(if (again) R.string.online_next else R.string.online_best), search::takeNext, Modifier.fillMaxWidth(), main = true, enabled = search.fetching == null)
            } else item { Text(stringResource(if (search.hasSources) R.string.online_none else R.string.online_no_source), Modifier.padding(8.dp), Palette.secondary) }
        }
        search.failure?.let { item { Problem(explain(it)) } }
        if (search.nothingLeft) item { Problem(stringResource(R.string.online_nothing_left)) }
        items(search.results, { it.id }) { Found(it, search) }
        items(search.problems.entries.toList(), { it.key.name }) { (service, error) -> Problem("${service.title} : ${explain(error)}") }
        if (search.problems.isNotEmpty() && !search.isSearching) item { ActionButton(stringResource(R.string.retry), search::again, icon = Icons.replay) }
        item { Box(Modifier.padding(bottom = 20.dp)) }
    }
}

@Composable
private fun Found(item: RankedSubtitle, search: SubtitleSearch) {
    val match = when (item.match) {
        RankedSubtitle.Match.EXACT -> R.string.online_exact
        RankedSubtitle.Match.SAME_RELEASE -> R.string.online_same_release
        RankedSubtitle.Match.SAME_ORIGIN -> R.string.online_same_origin
        RankedSubtitle.Match.OTHER_RELEASE -> R.string.online_other
        RankedSubtitle.Match.UNKNOWN -> null
    }
    val about = listOfNotNull(
        Languages.display(item.subtitle.language).takeIf { item.subtitle.language != search.languages.first() }, match?.let { stringResource(it) },
        stringResource(R.string.online_hearing).takeIf { item.subtitle.isHearingImpaired }, stringResource(R.string.online_forced).takeIf { item.subtitle.isForced },
        stringResource(R.string.online_machine).takeIf { item.subtitle.isMachineMade }, item.services.joinToString(", ") { it.title },
    ).joinToString(" · ")
    Choice(item.release ?: item.subtitle.service.title, item.id == search.last, about = about, isBusy = item.id == search.fetching) { search.take(item) }
}

@Composable
private fun LanguageList(search: SubtitleSearch, onDone: () -> Unit) {
    val first = firstFocus()
    val choices = remember { (search.languages + Languages.preferred() + Languages.common.sortedBy(Languages::display)).distinct() }
    LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        item { Text(stringResource(R.string.online_language), Modifier.padding(start = 8.dp, top = 20.dp, bottom = 8.dp), style = Type.section) }
        items(choices.size) { i -> Choice(Languages.display(choices[i]), choices[i] == search.languages.first(), if (i == 0) first else Modifier) { search.change(choices[i]); onDone() } }
        item { Box(Modifier.padding(bottom = 20.dp)) }
    }
}

@Composable
internal fun name(track: Track) = track.name ?: stringResource(R.string.track_unknown, track.index + 1)

@Composable
private fun Problem(text: String) = Text(text, Modifier.padding(horizontal = 8.dp, vertical = 4.dp), Palette.secondary, style = Type.small)

@Composable
private fun Entry(icon: ImageVector, text: String, onPick: () -> Unit) {
    Pressable(onPick, Modifier.fillMaxWidth(), grows = false) {
        Row(Modifier.fillMaxWidth().padding(12.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Icon(icon, null, Modifier.size(20.dp), Palette.text)
            Text(text)
        }
    }
}

@Composable
internal fun Choice(text: String, isChosen: Boolean, modifier: Modifier = Modifier, about: String? = null, isBusy: Boolean = false, onPick: () -> Unit) {
    Pressable(onPick, modifier.fillMaxWidth().semantics { selected = isChosen }, grows = false) {
        Row(Modifier.fillMaxWidth().padding(12.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Box(Modifier.size(20.dp)) {
                if (isBusy) CircularProgressIndicator(Modifier.size(20.dp), Palette.progress, strokeWidth = 2.dp) else if (isChosen) Icon(Icons.check, null, tint = Palette.text)
            }
            Column {
                Text(text, maxLines = 2, overflow = TextOverflow.Ellipsis, style = if (isChosen) Type.label else Type.body)
                if (!about.isNullOrEmpty()) Text(about, color = Palette.secondary, style = Type.small)
            }
        }
    }
}
