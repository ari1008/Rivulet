// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.people.subscriptionHere
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Type
import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.produceState
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.Programme
import com.ari1008.tribune.live.dayName
import com.ari1008.tribune.live.hour
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.duration
import com.ari1008.tribune.ui.explain
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.time.DayOfWeek
import java.time.Instant
import java.time.ZoneId
import java.time.format.TextStyle
import java.time.temporal.WeekFields

private enum class Extent { ONCE, SERIES, NEW }
private const val DAY_MS = 86_400_000L

/** Asks once for the notification that says what records. It works without. */
@Composable
internal fun rememberNotificationAsk(): () -> Unit {
    val context = LocalContext.current
    val asked = remember { context.getSharedPreferences("asked", Context.MODE_PRIVATE) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }
    return {
        if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED && !asked.contains("notifications")) {
            asked.edit().putBoolean("notifications", true).apply()
            ask.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
}

/** Where, when and how often to record a channel: [programme], or from now on when the guide has nothing for it. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun RecordSheet(app: TribuneApp, channel: Channel, programme: Programme?, onClose: () -> Unit, onRecording: () -> Unit = {}) {
    val opened = remember { System.currentTimeMillis() }
    val live by app.live.state.collectAsStateWithLifecycle()
    val server by app.dispatcharr.state.collectAsStateWithLifecycle()
    val hasServer = remember(server.link) { app.subscription.value.isHome && app.dispatcharr.canRecord(channel) }
    var onServer by remember { mutableStateOf(hasServer) }
    var start by remember { mutableLongStateOf(programme?.start ?: opened) }
    var minutes by remember { mutableIntStateOf(programme?.let { ((it.stop - it.start + MINUTE_MS - 1) / MINUTE_MS).toInt().coerceAtLeast(1) } ?: 60) }
    var early by remember { mutableIntStateOf(0) }
    // Channels run late more often than early.
    var late by remember { mutableIntStateOf(if (programme != null) 5 else 0) }
    var days by remember { mutableStateOf(emptySet<Int>()) }
    var more by remember { mutableStateOf(false) }
    var extent by remember { mutableStateOf(Extent.ONCE) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    val scope = rememberCoroutineScope()
    val ask = rememberNotificationAsk()
    val button = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { button.requestFocus() } }
    // Asked only once Dispatcharr is chosen, and nothing is made there before the button is pressed.
    val series by produceState(emptyList<Boolean>(), onServer) { value = if (onServer && programme != null) runCatching { app.dispatcharr.series(channel, programme) }.getOrDefault(emptyList()) else emptyList() }
    val plan = RecordingPlan("new", ChannelRef(channel), programme?.title ?: channel.name, start, minutes, days, early, late, who = subscriptionHere(app).who)
    val window = plan.window(opened)
    val oneStream = live.source?.connections == 1
    val clash = oneStream && window != null && (RecordingRules.overlap(plan.core(window), app.recordings.windowsBeside(null)) || subscriptionHere(app).isHome && server.recordings.any { !it.isOver && it.start < window.end && it.end > window.start })

    fun record() {
        if (busy || window == null) return
        error = null
        if (!onServer) {
            ask()
            app.recordings.schedule(plan.copy(id = java.util.UUID.randomUUID().toString()))
            if (window.start <= System.currentTimeMillis()) onRecording()
            onClose()
            return
        }
        busy = true
        scope.launch {
            try {
                if (extent == Extent.ONCE || programme == null) app.dispatcharr.record(channel, programme, maxOf(window.start, System.currentTimeMillis()), window.end)
                else app.dispatcharr.recordSeries(channel, programme, onlyNew = extent == Extent.NEW)
                onClose()
            } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
            busy = false
        }
    }

    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            Modifier.padding(16.dp).widthIn(max = 540.dp).background(Palette.surface, RoundedCornerShape(18.dp)).verticalScroll(rememberScrollState()).padding(20.dp), Arrangement.spacedBy(12.dp),
        ) {
            Text(programme?.title ?: channel.name, style = Type.page, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (window != null) Text(listOfNotNull(dayName(plan.core(window).start), "${hour(plan.core(window).start)} – ${hour(plan.core(window).end)}", channel.name.takeIf { programme != null }).joinToString(" · "), color = Palette.secondary, style = Type.label)
            else Text(stringResource(R.string.record_over), color = Palette.progress, style = Type.label)

            if (hasServer) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Chip(stringResource(R.string.record_on_server), onServer, { onServer = true })
                Chip(stringResource(R.string.record_here), !onServer, { onServer = false })
            }
            if (programme == null) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (length in listOf(30, 60, 120, 180)) Chip(duration(length * MINUTE_MS), minutes == length, { minutes = length })
            }
            if (onServer && series.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Chip(stringResource(R.string.record_once), extent == Extent.ONCE, { extent = Extent.ONCE })
                if (false in series) Chip(stringResource(R.string.record_series), extent == Extent.SERIES, { extent = Extent.SERIES })
                if (true in series) Chip(stringResource(R.string.record_new), extent == Extent.NEW, { extent = Extent.NEW })
            }

            ActionButton(stringResource(if (busy) R.string.record_asking else if (window != null && window.start > opened) R.string.record_plan else R.string.record), ::record, Modifier.fillMaxWidth().focusRequester(button), Icons.record, main = true, enabled = !busy && window != null)
            error?.let { Text(explain(it), color = Palette.progress) }

            if (extent == Extent.ONCE) {
                Chip(stringResource(R.string.record_settings), more, { more = !more }, icon = if (more) Icons.up else Icons.down)
                if (more) {
                    val today = start - opened < DAY_MS && dayName(start) == dayName(opened)
                    Stepper(stringResource(R.string.record_day), if (today) stringResource(R.string.today) else android.text.format.DateFormat.getMediumDateFormat(LocalContext.current).format(java.util.Date(start)), { if (start - DAY_MS > opened - DAY_MS / 2) start -= DAY_MS }, { start += DAY_MS })
                    Stepper(stringResource(R.string.record_start), hour(start), { start -= 5 * MINUTE_MS }, { start += 5 * MINUTE_MS })
                    Stepper(stringResource(R.string.record_length), duration(minutes * MINUTE_MS), { minutes = (minutes - 5).coerceAtLeast(5) }, { minutes = (minutes + 5).coerceAtMost(720) })
                    Stepper(stringResource(R.string.record_early), margin(early), { early = less(early) }, { early = greater(early) })
                    Stepper(stringResource(R.string.record_late), margin(late), { late = less(late) }, { late = greater(late) })
                    if (!onServer) {
                        Text(stringResource(R.string.record_repeat), style = Type.label)
                        val locale = LocalConfiguration.current.locales[0]
                        val first = WeekFields.of(locale).firstDayOfWeek
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            for (day in (0L..6L).map { first.plus(it) }) Chip(day.getDisplayName(TextStyle.SHORT, locale), day.value in days, { days = if (day.value in days) days - day.value else days + day.value })
                        }
                    }
                }
            }

            val notes = listOfNotNull(
                if (clash) stringResource(R.string.record_clash) else null,
                if (oneStream) stringResource(R.string.record_one_stream) else null,
                if (onServer) stringResource(R.string.record_server_about) else stringResource(R.string.record_here_about, Formatter.formatShortFileSize(LocalContext.current, app.recordings.freeSpace)),
            )
            for (note in notes) Text(note, color = if (note == notes.first() && clash) Palette.progress else Palette.secondary, style = Type.small)
            ActionButton(stringResource(R.string.cancel), onClose)
        }
    }
}

private val MARGINS = listOf(0, 1, 2, 5, 10, 15, 30, 60)
private fun less(from: Int) = MARGINS.lastOrNull { it < from } ?: 0
private fun greater(from: Int) = MARGINS.firstOrNull { it > from } ?: MARGINS.last()
@Composable
private fun margin(minutes: Int) = if (minutes == 0) stringResource(R.string.none) else duration(minutes * MINUTE_MS)

@Composable
private fun Stepper(name: String, value: String, onLess: () -> Unit, onMore: () -> Unit) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
        Text(name, Modifier.weight(1f), style = Type.label)
        RoundButton(Icons.minus, stringResource(R.string.less, name), onLess, size = 40.dp, tint = Palette.raised)
        Text(value, Modifier.widthIn(min = 84.dp), style = Type.label, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        RoundButton(Icons.plus, stringResource(R.string.more, name), onMore, size = 40.dp, tint = Palette.raised)
    }
}
