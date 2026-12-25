// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.recording

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.Vault
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.Programme
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString
import okhttp3.OkHttpClient

data class ServerRecorderState(
    val link: DispatcharrLink? = null,
    val recordings: List<ServerRecording> = emptyList(), val rules: List<SeriesRule> = emptyList(),
    val error: Throwable? = null, val isReading: Boolean = false, val wasRead: Boolean = false,
)

/** The person's Dispatcharr, which records the channels of the same subscription on its own disk, with this device off. */
class ServerRecorder(private val vault: Vault, private val http: OkHttpClient, private val scope: CoroutineScope) {
    private val _state = MutableStateFlow(ServerRecorderState(vault.read(NAME)?.let { runCatching { EmbyJson.decodeFromString<DispatcharrLink>(it) }.getOrNull() }))
    val state = _state.asStateFlow()
    /** Recordings the viewer chose to cut by watching something else: asked once each. */
    var accepted by mutableStateOf(emptySet<Int>()); private set
    fun accept(id: Int) { accepted = accepted + id }
    private var reading: Job? = null
    private var readAt = 0L
    private val channels = HashMap<String, ServerChannel>()
    private val sources = HashMap<Int, Pair<String?, Int?>>()

    fun client(): Dispatcharr? = _state.value.link?.let { Dispatcharr(it, http) }
    private fun need() = client() ?: throw DispatcharrError.KeyRefused()

    /** Checks before it keeps. The password is used once and never kept: the key stands for it. */
    suspend fun connect(typed: String, name: String, password: String, key: String) {
        val address = DispatcharrLink.address(typed) ?: throw DispatcharrError.NotDispatcharr()
        val link = DispatcharrLink(address, key.trim().ifEmpty { Dispatcharr.key(address, name.trim(), password, http) })
        Dispatcharr(link, http).check()
        vault.write(NAME, EmbyJson.encodeToString(link))
        channels.clear(); sources.clear()
        _state.value = ServerRecorderState(link)
        refresh()
    }

    fun disconnect() { reading?.cancel(); vault.write(NAME, null); _state.value = ServerRecorderState() }

    /** Asked by whatever opens a channel too, so not twice in a few seconds. */
    fun refresh(force: Boolean = true) {
        val client = client() ?: return
        if (reading?.isActive == true || !force && System.currentTimeMillis() - readAt < 15_000) return
        reading = scope.launch {
            _state.update { it.copy(isReading = true) }
            try {
                val rules = runCatching { client.rules() }.getOrDefault(emptyList())
                val found = client.recordings(System.currentTimeMillis())
                for (channel in found.map { it.serverChannel }.toSet()) if (channel !in sources) runCatching { client.source(channel) }.getOrNull()?.let { sources[channel] = it }
                readAt = System.currentTimeMillis()
                _state.update { it.copy(recordings = found.map { r -> sources[r.serverChannel]?.let { (name, id) -> r.copy(channelName = name, providerId = id) } ?: r }, rules = rules, error = null, isReading = false, wasRead = true) }
            } catch (e: CancellationException) { throw e } catch (e: Exception) { _state.update { it.copy(error = e, isReading = false) } }
        }
    }

    /** Null when the channel is not one of a subscription, which is all Dispatcharr can recognise. */
    fun canRecord(channel: Channel) = _state.value.link != null && Dispatcharr.streamNumber(channel) != null

    private suspend fun channel(channel: Channel, creating: Boolean): ServerChannel? {
        channels[channel.id]?.let { return it }
        // The guide's own id comes first when the list gives one.
        val tvgId = channel.guideNames.firstOrNull { it != channel.provided }
        return need().channel(Dispatcharr.streamNumber(channel) ?: throw DispatcharrError.NoStream(), channel.provided, tvgId, creating)?.also { channels[channel.id] = it }
    }

    /** Which of "every episode" and "new ones" it can follow. Asking changes nothing on the server. */
    suspend fun series(channel: Channel, programme: Programme): List<Boolean> {
        val found = channel(channel, creating = false) ?: return emptyList()
        val guide = need().guide(found) ?: return emptyList()
        return listOf(false, true).filter { runCatching { need().matches(guide, programme.title, it) }.getOrDefault(false) }
    }

    suspend fun record(channel: Channel, programme: Programme?, start: Long, end: Long) {
        val target = channel(channel, creating = true) ?: throw DispatcharrError.NoStream()
        need().record(target.id, start, end, channel.id, programme, programme?.let { need().guide(target)?.tvgId })
        refresh()
    }

    suspend fun recordSeries(channel: Channel, programme: Programme, onlyNew: Boolean) {
        val target = channel(channel, creating = true) ?: throw DispatcharrError.NoStream()
        need().addRule(need().guide(target) ?: throw DispatcharrError.NoStream(), programme.title, onlyNew, target.id)
        refresh()
    }

    /** Stops what runs, which keeps what was recorded, and erases anything else. */
    suspend fun remove(recording: ServerRecording) { if (recording.state == ServerRecording.State.RUNNING) need().stop(recording.id) else need().delete(recording.id); refresh() }
    suspend fun remove(rule: SeriesRule) { need().delete(rule); refresh() }

    private companion object { const val NAME = "dispatcharr" }
}
