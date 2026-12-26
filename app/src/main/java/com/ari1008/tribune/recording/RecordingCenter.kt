// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import android.content.Context
import android.util.AtomicFile
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.cast.LiveCastSource
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.await
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.LiveTv
import com.ari1008.tribune.live.ReplayId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.UUID

/** What this device records, its files, and the copies of what Dispatcharr recorded. [RecordingService] keeps the app alive meanwhile. */
class RecordingCenter(private val context: Context, private val app: TribuneApp, private val scope: CoroutineScope) {
    private val folder = File(context.filesDir, "recordings").apply { mkdirs() }
    private val index = AtomicFile(File(context.filesDir, "recordings.json"))
    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }

    private val first = runCatching { json.decodeFromString<RecordingsFile>(index.readFully().decodeToString()) }.getOrDefault(RecordingsFile())
    private val _plans = MutableStateFlow(first.plans)
    val plans: StateFlow<List<RecordingPlan>> = _plans.asStateFlow()
    private val _all = MutableStateFlow(first.recordings.map { RecordingRules.reopened(it, File(folder, it.file).length(), System.currentTimeMillis()) })
    val all: StateFlow<List<Recording>> = _all.asStateFlow()

    private val jobs = HashMap<String, Job>()
    private val _isBusy = MutableStateFlow(false)
    val isBusy: StateFlow<Boolean> = _isBusy.asStateFlow()
    private fun live(who: String?) = app.subscription(who).live
    private fun oneStream(who: String?) = live(who).state.value.source?.connections == 1

    fun start() {
        scope.launch(Dispatchers.IO) {
            val kept = first.recordings.mapTo(HashSet()) { it.file }
            folder.listFiles()?.filter { it.name !in kept }?.forEach { it.delete() }
            // A file's size moves all the time and is read again from the file: only the rest is worth writing.
            combine(plans, all.map { list -> list.map { if (it.isRunning || it.state == RecordingState.COPYING) it.copy(bytes = 0) else it } }.distinctUntilChanged()) { p, r -> RecordingsFile(p, r) }.conflate().collect(::write)
        }
        _all.value.filter { it.state == RecordingState.COPYING }.forEach(::copy)
        if (_plans.value.isEmpty()) return
        arm()
        // How many streams the subscription allows is known a moment later, and decides of the margins.
        for (live in _plans.value.map { it.who }.distinct().map(::live)) {
            live.open()
            scope.launch { live.state.map { it.source?.connections }.distinctUntilChanged().collect { arm() } }
        }
    }

    private fun write(file: RecordingsFile) {
        val out = try { index.startWrite() } catch (_: IOException) { return }
        try { out.write(json.encodeToString(file).toByteArray()); index.finishWrite(out) } catch (_: IOException) { index.failWrite(out) }
    }

    fun file(recording: Recording) = File(folder, recording.file)
    val freeSpace get() = folder.usableSpace
    /** The recording of this channel that runs now: what is watched then comes from its file, and the stream is opened once. */
    fun running(channel: String): Recording? = _all.value.firstOrNull { it.isRunning && it.channel.id == channel && it.who == app.subscription.value.who }
    private fun change(id: String, how: (Recording) -> Recording) = _all.update { list -> list.map { if (it.id == id) how(it) else it } }

    // Plans

    fun schedule(plan: RecordingPlan) { _plans.update { list -> list.filterNot { it.id == plan.id } + plan }; arm() }

    fun recordNow(channel: Channel, title: String, start: Long, minutes: Int) =
        schedule(RecordingPlan(UUID.randomUUID().toString(), ChannelRef(channel), title, start, minutes, who = app.subscription.value.who))

    fun cancel(plan: RecordingPlan) {
        _all.value.firstOrNull { it.isRunning && it.plan == plan.id }?.let { stop(it.id) }
        _plans.update { list -> list.filterNot { it.id == plan.id } }
        arm()
    }

    /** Each subscription has its own streams. */
    private fun windows(): Map<RecordingPlan, Window> = _plans.value.groupBy { it.who }.flatMap { (who, plans) -> RecordingRules.windows(plans, System.currentTimeMillis(), oneStream(who)).toList() }.toMap()
    fun windowsBeside(id: String?): Collection<Window> = windows().filterKeys { it.id != id && it.who == app.subscription.value.who }.values

    /** Starts what is due and sets the alarm for what follows. Asking twice changes nothing. */
    fun arm() {
        val now = System.currentTimeMillis()
        val windows = windows()
        RecordingRules.missed(_plans.value, _all.value, now).let { missed -> if (missed.isNotEmpty()) _all.update { it + missed } }
        // A plan that is over and never comes back has nothing left to do.
        _plans.update { list -> list.filter { it in windows || it.window(now) != null || isRunning(it) } }
        for ((plan, window) in windows) if (now >= window.start && !isRunning(plan)) { if (now < window.end) run(plan, window) else over(plan, window) }
        RecordingAlarm.set(context, windows.filter { !isRunning(it.key) }.values.minOfOrNull { it.start }?.takeIf { it > now })
    }

    private fun isRunning(plan: RecordingPlan) = _all.value.any { it.isRunning && it.plan == plan.id }
    private fun over(plan: RecordingPlan, window: Window) = _plans.update { list ->
        // Its full window, margins given up included, or it would start again for the minutes left.
        if (plan.weekdays.isEmpty()) list.filterNot { it.id == plan.id } else list.map { if (it.id == plan.id) it.copy(done = maxOf(window.start, plan.window(window.start)?.start ?: 0)) else it }
    }

    // Recording

    private fun run(plan: RecordingPlan, window: Window) {
        val now = System.currentTimeMillis()
        val recording = Recording(UUID.randomUUID().toString(), plan.id, plan.channel, plan.title, maxOf(now, window.start), window.end, RecordingState.RECORDING, who = plan.who)
        _all.update { it + recording }
        begin(recording.id) {
            val trouble = try {
                if (freeSpace < RecordingRules.MARGIN) throw CaptureStopped(RecordingTrouble.NO_SPACE)
                val live = live(plan.who)
                val channel = live.find(plan.channel.id)
                val address = channel?.let { it.url ?: live.state.value.source?.stream(it.id.removePrefix("xc")) } ?: throw CaptureStopped(RecordingTrouble.NO_CHANNEL)
                if (oneStream(plan.who)) {
                    // What was planned goes before a channel left on the TV.
                    if (app.cast.source is LiveCastSource) withContext(Dispatchers.Main) { app.cast.stop() }
                    app.line.takeAlone(recording)
                } else app.line.take(recording)
                LiveCapture(app.http, channel.headers).record(address, file(recording), { until(plan, recording) }) { bytes -> change(recording.id) { it.copy(bytes = bytes) } }
                null
            } catch (e: CancellationException) {
                // Stopped by hand: what was recorded stays.
                finish(recording, RecordingState.STOPPED, null)
                over(plan, window)
                throw e
            } catch (e: CaptureStopped) { e.trouble } catch (_: IOException) { RecordingTrouble.NO_SPACE } finally { app.line.release(recording) }
            finish(recording, if (trouble == null) RecordingState.DONE else RecordingState.FAILED, trouble)
            over(plan, window)
            _all.value.firstOrNull { it.id == recording.id }?.let { RecordingService.tell(context, it, app.adults.shield.value) }
        }
    }

    /** A plan added since can take the end of the margin. */
    private fun until(plan: RecordingPlan, recording: Recording): Long {
        if (!oneStream(plan.who)) return recording.until
        val end = _plans.value.filter { it.id != plan.id && it.who == plan.who }.mapNotNull { other -> other.window(System.currentTimeMillis())?.let { other.core(it).start } }.filter { it >= recording.until - plan.late * MINUTE_MS }.minOrNull()
        return minOf(recording.until, end ?: recording.until)
    }

    private fun finish(recording: Recording, state: RecordingState, trouble: RecordingTrouble?) {
        val bytes = file(recording).length()
        change(recording.id) { it.copy(state = state, trouble = trouble, bytes = bytes, endedAt = System.currentTimeMillis()) }
    }

    fun stop(id: String) { jobs[id]?.cancel() }

    fun delete(id: String) {
        val gone = _all.value.firstOrNull { it.id == id } ?: return
        jobs[id]?.cancel()
        _all.update { list -> list.filterNot { it.id == id } }
        scope.launch(Dispatchers.IO) { jobs[id]?.join(); file(gone).delete() }
    }

    /** Nothing says any more which ones they are once the subscription is gone. */
    fun removeAdults() {
        val shield = app.adults.shield.value.copy(isOpen = false)
        _all.value.filter { it.who == null && it.channel.isHidden(shield) }.forEach { delete(it.id) }
        _plans.value.filter { it.who == null && it.channel.isHidden(shield) }.forEach(::cancel)
    }

    /** All that came from the subscription someone had for themselves. */
    fun removeAll(who: String) { _all.value.filter { it.who == who }.forEach { delete(it.id) }; _plans.value.filter { it.who == who }.forEach(::cancel) }

    private fun begin(id: String, work: suspend CoroutineScope.() -> Unit) {
        _isBusy.value = true
        val job = scope.launch(start = kotlinx.coroutines.CoroutineStart.LAZY, block = work)
        jobs[id] = job
        job.invokeOnCompletion { scope.launch { jobs.remove(id, job); arm(); _isBusy.value = jobs.isNotEmpty() } }
        RecordingService.start(context)
        job.start()
    }

    // Copies of Dispatcharr's recordings

    fun copyOf(server: ServerRecording): Recording? = _all.value.firstOrNull { it.server == server.id && it.start == server.start }

    fun copy(server: ServerRecording, channel: ChannelRef) {
        if (copyOf(server) != null) return
        val recording = Recording(UUID.randomUUID().toString(), null, channel, server.title, server.start, server.end, RecordingState.COPYING, server = server.id, total = server.bytes)
        _all.update { it + recording }
        copy(recording)
    }

    fun retry(id: String) {
        change(id) { it.copy(state = RecordingState.COPYING, trouble = null, endedAt = null) }
        _all.value.firstOrNull { it.id == id }?.let(::copy)
    }

    // Copies of what a channel's provider kept

    fun copyReplay(channel: Channel, title: String, start: Long, stop: Long) {
        val who = app.subscription.value.who
        if (_all.value.any { it.isReplay && it.who == who && it.channel.id == channel.replayId && it.start == start }) return
        val recording = Recording(UUID.randomUUID().toString(), null, ChannelRef(channel).copy(id = channel.replayId), title, start, stop, RecordingState.COPYING, isReplay = true, who = who)
        _all.update { it + recording }
        copy(recording)
    }

    /** Whether a recording that failed or was cut can be taken whole from the channel's archive. */
    fun canRepair(recording: Recording, channel: Channel?, now: Long): Boolean =
        recording.server == null && (recording.state == RecordingState.FAILED || recording.state == RecordingState.CUT) && recording.until < now && channel?.archive?.covers(recording.start, now) == true

    fun repair(id: String) {
        change(id) { it.copy(state = RecordingState.COPYING, trouble = null, endedAt = null, isReplay = true) }
        _all.value.firstOrNull { it.id == id }?.let(::copy)
    }

    /** The one stream is asked for once nobody watches: the archive waits, people do not. */
    private suspend fun fetchReplay(recording: Recording) {
        val asked = ReplayId(recording.channel.id, recording.start, recording.until, recording.title)
        val part = File(folder, "${recording.id}.part.ts")
        try {
            for (wait in listOf(3_000L, 10_000L, 30_000L, -1L)) {
                if (oneStream(recording.who)) app.line.isTaken.first { !it }
                val replay = live(recording.who).replay(asked, evenHidden = true) ?: throw CaptureStopped(RecordingTrouble.NO_CHANNEL)
                val address = replay.opened(0, System.currentTimeMillis())?.first ?: throw CaptureStopped(RecordingTrouble.NO_CHANNEL)
                val trouble = try {
                    if (freeSpace < RecordingRules.MARGIN) throw CaptureStopped(RecordingTrouble.NO_SPACE)
                    if (oneStream(recording.who)) app.line.takeAlone(recording) else app.line.take(recording)
                    LiveCapture(app.http, replay.channel.headers).copyWhole(address, part) { bytes -> change(recording.id) { it.copy(bytes = bytes) } }
                    withContext(Dispatchers.IO) { if (!part.renameTo(file(recording))) throw CaptureStopped(RecordingTrouble.NO_SPACE) }
                    return
                } catch (e: CaptureStopped) { e.trouble } catch (_: ServerError) { RecordingTrouble.NO_ANSWER } catch (_: IOException) { RecordingTrouble.NO_ANSWER } finally { app.line.release(recording) }
                if (wait < 0 || trouble != RecordingTrouble.NO_ANSWER && trouble != RecordingTrouble.REFUSED) throw CaptureStopped(trouble)
                delay(wait)
            }
        } finally { part.delete() }
    }

    private fun copy(recording: Recording) = begin(recording.id) {
        if (recording.isReplay) {
            // What a first try recorded is still there when the archive gives nothing.
            fun left(state: RecordingState, trouble: RecordingTrouble?) = if (file(recording).length() > 0) finish(recording, RecordingState.CUT, null) else finish(recording, state, trouble)
            try { fetchReplay(recording); finish(recording, RecordingState.DONE, null) }
            catch (e: CancellationException) { left(RecordingState.FAILED, RecordingTrouble.NO_ANSWER); throw e }
            catch (e: CaptureStopped) { left(RecordingState.FAILED, e.trouble) }
            return@begin
        }
        var tries = 0
        while (true) {
            val before = file(recording).length()
            val trouble = try { fetch(recording); null } catch (e: CaptureStopped) { e.trouble } catch (_: ServerError) { RecordingTrouble.NO_ANSWER } catch (_: IOException) { RecordingTrouble.NO_ANSWER }
            if (trouble == null) return@begin finish(recording, RecordingState.DONE, null)
            tries = if (file(recording).length() > before) 0 else tries + 1
            if (trouble != RecordingTrouble.NO_ANSWER || tries > COPY_WAITS.size) return@begin finish(recording, RecordingState.FAILED, trouble)
            delay(COPY_WAITS[(tries - 1).coerceAtLeast(0)])
        }
    }

    private suspend fun fetch(recording: Recording) = coroutineScope {
        val server = app.dispatcharr.client() ?: throw CaptureStopped(RecordingTrouble.KEY_REFUSED)
        val file = file(recording)
        val have = withContext(Dispatchers.IO) { file.length() }
        val request = server.file(recording.server ?: return@coroutineScope).apply { if (have > 0) header("Range", "bytes=$have-") }
        val call = app.http.newCall(request.build())
        val guard = launch(Dispatchers.Default) { try { awaitCancellation() } finally { call.cancel() } }
        try {
            call.await().use { answer ->
                when (answer.code) {
                    in 200..299 -> Unit
                    416 -> if (recording.total == null || have >= recording.total) return@coroutineScope else { file.delete(); throw IOException() }
                    401, 403 -> throw CaptureStopped(RecordingTrouble.KEY_REFUSED)
                    404 -> throw CaptureStopped(RecordingTrouble.SERVER_GONE)
                    in 500..599 -> throw CaptureStopped(RecordingTrouble.NO_ANSWER)
                    else -> throw CaptureStopped(RecordingTrouble.REFUSED)
                }
                val from = if (answer.code == 206) have else 0
                val total = answer.body.contentLength().takeIf { it > 0 }?.plus(from)
                if (total != null && freeSpace < total - from + RecordingRules.MARGIN) throw CaptureStopped(RecordingTrouble.NO_SPACE)
                change(recording.id) { it.copy(total = total ?: it.total, bytes = from) }
                withContext(Dispatchers.IO) {
                    FileOutputStream(file, from > 0).use { out ->
                        val piece = ByteArray(1 shl 16)
                        val stream = answer.body.byteStream()
                        var bytes = from; var told = 0L
                        while (true) {
                            ensureActive()
                            val read = stream.read(piece)
                            if (read < 0) break
                            // Without its file, the server sends to the list of the pieces it recorded.
                            if (bytes == 0L && !isMatroska(piece, read)) throw CaptureStopped(RecordingTrouble.SERVER_GONE)
                            try { out.write(piece, 0, read) } catch (_: IOException) { throw CaptureStopped(RecordingTrouble.NO_SPACE) }
                            bytes += read
                            val now = System.currentTimeMillis()
                            if (now - told > 700) { told = now; val sofar = bytes; change(recording.id) { it.copy(bytes = sofar) } }
                        }
                        if (total != null && bytes < total) throw IOException()
                    }
                }
            }
        } finally { guard.cancel() }
    }

    companion object {
        private val COPY_WAITS = listOf(2_000L, 5_000L, 15_000L, 30_000L, 60_000L)
        internal fun isMatroska(bytes: ByteArray, count: Int) = count >= 4 && bytes[0] == 0x1A.toByte() && bytes[1] == 0x45.toByte() && bytes[2] == 0xDF.toByte() && bytes[3] == 0xA3.toByte()
    }
}
