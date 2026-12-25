// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient

/** Plays on a Chromecast and drives it: the remote control's page, the notification and the lock screen all go through here. On the main thread. */
class CastController(
    private val http: OkHttpClient, private val scope: CoroutineScope,
    /** Keeps the app awake while something is cast, and lets it go after. */
    private val onActive: (Boolean) -> Unit,
) {
    enum class Phase { CONNECTING, LOADING, PLAYING, PAUSED, BUFFERING, ENDED, FAILED }

    /** The device in use; null when nothing is cast. */
    var device by mutableStateOf<CastDevice?>(null); private set
    var phase by mutableStateOf(Phase.CONNECTING); private set
    var error by mutableStateOf<Throwable?>(null); private set
    var volume by mutableStateOf<CastVolume?>(null); private set
    var source by mutableStateOf<CastSource?>(null); private set
    var item by mutableStateOf<CastItem?>(null); private set
    var next by mutableStateOf<CastSource?>(null); private set
    /** Goes on by itself between two reports of the TV. */
    var positionMs by mutableLongStateOf(0L); private set
    /** The notification follows what changes here. */
    var onChange: () -> Unit = {}

    private var client: CastClient? = null
    private var relay: CastRelay? = null
    private var status: CastStatus? = null
    private var work: Job? = null
    private var clock: Job? = null
    private var following: Job? = null
    private var lastMs = 0L
    /** A skip or a drag on its way to the TV. */
    private var pendingMs: Long? = null
    /** The TV refused the server's own address once; the rest of this title comes through this device. */
    private var usesRelay = false

    val isActive get() = device != null
    val isPlaying get() = phase == Phase.PLAYING || phase == Phase.BUFFERING
    val isBusy get() = phase == Phase.CONNECTING || phase == Phase.LOADING || phase == Phase.BUFFERING
    val durationMs get() = status?.durationMs ?: source?.durationMs ?: 0

    private fun position() = pendingMs ?: status?.position(System.currentTimeMillis()) ?: lastMs

    // Starting

    /** Connects to [device] and plays [source] there. */
    fun start(source: CastSource, device: CastDevice) {
        stop()
        this.device = device
        onActive(true)
        clock = scope.launch { while (true) { delay(1_000); beat() } }
        play(source)
    }

    /** Plays something else on the connected device. */
    fun play(source: CastSource) {
        if (!isActive) return
        finishSource()
        this.source = source
        item = source.item
        usesRelay = false; lastMs = 0; positionMs = 0
        following = scope.launch { next = runCatching { source.next() }.getOrNull(); onChange() }
        load(null)
    }

    private fun load(atMs: Long?) {
        val source = source ?: return
        val device = device ?: return
        work?.cancel()
        if (atMs != null) lastMs = atMs
        status = null; pendingMs = null; error = null
        client?.leaveMedia()
        set(if (client == null) Phase.CONNECTING else Phase.LOADING)
        work = scope.launch {
            try {
                val client = connected(device)
                set(Phase.LOADING)
                closeRelay()
                val stream = source.open(atMs)
                val address = address(stream, client)
                lastMs = stream.startMs; positionMs = lastMs
                item = source.item.also { client.load(CastMedia(address, it.title, it.subtitle, it.artwork, it.isLive, stream.startMs, source.durationMs)) }
                source.loaded()
                onChange()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e !is CastError.CannotPlay || !retryThroughRelay()) fail(e)
            }
        }
    }

    private suspend fun connected(device: CastDevice): CastClient {
        client?.let { return it }
        val made = CastClient(device, scope)
        try { made.start() } catch (e: Throwable) { made.stop(closingPlayer = false); throw e }
        made.onMedia = ::heard
        made.onVolume = { volume = it; onChange() }
        made.onEnded = ::connectionEnded
        volume = made.volume
        client = made
        return made
    }

    /** The server's own address, or this device's when the stream has to pass through it. */
    private suspend fun address(stream: CastStream, client: CastClient): String {
        if (!stream.needsRelay && !usesRelay) return stream.address
        val here = client.localAddress ?: throw CastError.Unreachable()
        return CastRelay(stream.address, stream.headers, http).also { relay = it }.start(here)
    }

    private fun closeRelay() { relay?.stop(); relay = null }

    /** A server may not allow the TV's player, or have a certificate only this app trusts. */
    private fun retryThroughRelay(): Boolean {
        if (usesRelay || source?.item?.isLive != false) return false
        usesRelay = true
        load(lastMs)
        return true
    }

    // Controls

    fun toggle() = if (isPlaying) pause() else resume()
    fun pause() { client?.pause() }
    fun resume() { if (phase == Phase.ENDED) load(0) else client?.play() }
    fun retry() = load(lastMs.takeIf { it > 0 })

    /** Taps in a row add up: each starts from where the one before will land. */
    fun skip(ms: Long) = seekTo(position() + ms)
    fun seekTo(ms: Long) {
        if (status == null || source?.item?.isLive != false) return
        val target = ms.coerceIn(0, if (durationMs > 0) (durationMs - 1_000).coerceAtLeast(0) else Long.MAX_VALUE)
        pendingMs = target; positionMs = target
        client?.seek(target)
        onChange()
    }

    fun changeVolume(level: Float) {
        val now = volume?.takeIf { it.canChange } ?: return
        volume = now.copy(level = level.coerceIn(0f, 1f), isMuted = false)
        if (now.isMuted) client?.setMuted(false)
        client?.setVolume(level)
        onChange()
    }

    fun stepVolume(by: Int) = changeVolume((volume?.level ?: 0f) + by * VOLUME_STEP)
    fun mute(isMuted: Boolean) { client?.setMuted(isMuted) }
    fun chooseAudio(index: Int) { val at = position(); source?.chooseAudio(index); load(at) }
    fun chooseSubtitle(index: Int?) { val at = position(); source?.chooseSubtitle(index); load(at) }
    fun playNext() { next?.let(::play) }

    /** Ends playback on the TV and leaves it. */
    fun stop() {
        if (!isActive) return
        work?.cancel()
        finishSource()
        clock?.cancel()
        client?.let { it.onEnded = {}; it.stop(closingPlayer = true) }
        client = null
        source = null; item = null; volume = null; device = null; error = null
        phase = Phase.CONNECTING
        onActive(false)
    }

    /** The last word on the title that is leaving the TV. */
    private fun finishSource() {
        val leaving = source ?: return
        leaving.finish(position())
        following?.cancel()
        next = null; status = null; pendingMs = null; lastMs = 0
        closeRelay()
    }

    // What the TV says

    private fun heard(new: CastStatus) {
        if (new.state == CastStatus.State.IDLE && status == null && new.idleReason != "ERROR") return
        status = new
        if (new.timeMs > 0) lastMs = new.timeMs
        when (new.state) {
            CastStatus.State.PLAYING -> { pendingMs = null; set(Phase.PLAYING) }
            CastStatus.State.PAUSED -> { pendingMs = null; set(Phase.PAUSED) }
            CastStatus.State.BUFFERING, CastStatus.State.LOADING -> set(Phase.BUFFERING)
            CastStatus.State.IDLE -> when (new.idleReason) {
                "FINISHED" -> finished()
                "ERROR" -> if (!retryThroughRelay()) fail(CastError.CannotPlay())
                "CANCELLED" -> stop()
                // Another title is replacing this one.
                else -> Unit
            }
        }
    }

    private fun finished() {
        lastMs = maxOf(durationMs, lastMs)
        status = null
        val following = next
        if (following != null) return play(following)
        source?.finish(lastMs)
        positionMs = lastMs
        set(Phase.ENDED)
    }

    /** Wi-Fi drops while the TV plays on, so a lost connection is taken up again before giving up. */
    private fun connectionEnded(how: CastClient.Ending) {
        client = null
        if (how == CastClient.Ending.PLAYER_CLOSED) return stop()
        val device = device ?: return
        if (status == null) { work?.cancel(); return fail(CastError.Unreachable()) }
        lastMs = position()
        set(Phase.BUFFERING)
        work?.cancel()
        work = scope.launch {
            for (wait in longArrayOf(0, 2_000, 5_000)) {
                delay(wait)
                try {
                    val again = connected(device)
                    again.refresh()
                    if (again.media == null) load(lastMs.takeIf { source?.item?.isLive == false })
                    return@launch
                } catch (_: CastError) { }
            }
            fail(CastError.Unreachable())
        }
    }

    private fun fail(why: Throwable) {
        error = why
        closeRelay()
        client?.pause()
        set(Phase.FAILED)
    }

    private fun set(new: Phase) {
        val changed = phase != new
        phase = new
        positionMs = position()
        if (new == Phase.PLAYING || new == Phase.PAUSED) source?.moved(new == Phase.PAUSED, positionMs)
        if (changed) onChange()
    }

    /** Every second: the clock runs on, the server hears of it, and a channel's programme gives way to the next. */
    private fun beat() {
        val source = source ?: return
        if (phase == Phase.PLAYING) { positionMs = position(); source.tick(positionMs) }
        val now = source.item
        if (now != item) { item = now; onChange() }
    }

    companion object { const val VOLUME_STEP = 0.05f }
}
