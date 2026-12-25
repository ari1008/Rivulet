// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject

/** Drives one Cast device: opens Google's standard player on it, loads media and sends the controls. Lives on the main thread. */
class CastClient(device: CastDevice, scope: CoroutineScope, private val clock: () -> Long = System::currentTimeMillis) {
    enum class Ending { LOST, PLAYER_CLOSED }

    private val channel = CastChannel(device.host, device.port, scope)
    val localAddress get() = channel.localAddress
    var media: CastStatus? = null; private set
    var volume: CastVolume? = null; private set
    var onMedia: (CastStatus) -> Unit = {}
    var onVolume: (CastVolume) -> Unit = {}
    /** The connection dropped, or someone else took the TV or closed the player. */
    var onEnded: (Ending) -> Unit = {}

    private var player: CastReceiver.App? = null
    private var isOver = false
    /** The media being replaced: what the TV still says about it is not about the next one. */
    private var leaving: Int? = null
    private var lastRequest = 0
    private val waiting = HashMap<Int, CompletableDeferred<JsonObject>>()

    /** Connects and opens the player, or joins it when it is still open from before. */
    suspend fun start() {
        channel.onMessage = ::heard
        channel.onLost = { end(Ending.LOST) }
        channel.open()
        var status = CastReceiver.of(ask(toPlayer = false) { put("type", "GET_STATUS") })
        if (status.app?.id != PLAYER) status = CastReceiver.of(ask(toPlayer = false) { put("type", "LAUNCH"); put("appId", PLAYER) })
        val app = status.app?.takeIf { it.id == PLAYER } ?: throw CastError.CannotOpen()
        player = app
        channel.connect(app.transport)
    }

    /** Leaves the TV. [closingPlayer] puts it back on its home screen; without it the film plays on. */
    fun stop(closingPlayer: Boolean) {
        if (isOver) return
        isOver = true
        player?.takeIf { closingPlayer }?.let { app -> send(toPlayer = false) { put("type", "STOP"); put("sessionId", app.session) } }
        player = null
        channel.close()
        failWaiting()
    }

    /** Forgets what plays before something else is prepared: its stream may stop at once, and the TV reports that as an error. */
    fun leaveMedia() { leaving = media?.session ?: leaving; media = null }

    /** Returns once the TV has taken the media; playing starts a little later. */
    suspend fun load(media: CastMedia) {
        leaveMedia()
        val answer = ask(toPlayer = true) { media.request().forEach { (name, value) -> put(name, value) } }
        if (answer["type"].text != "MEDIA_STATUS") throw CastError.CannotPlay()
    }

    /** Asks what is playing, after joining a player that was already open. */
    suspend fun refresh() { ask(toPlayer = true) { put("type", "GET_STATUS") } }

    fun play() = control { put("type", "PLAY") }
    fun pause() = control { put("type", "PAUSE") }
    fun seek(ms: Long) = control { put("type", "SEEK"); put("currentTime", ms.coerceAtLeast(0) / 1000.0) }
    fun setVolume(level: Float) = send(toPlayer = false) { put("type", "SET_VOLUME"); putJsonObject("volume") { put("level", level.coerceIn(0f, 1f)) } }
    fun setMuted(muted: Boolean) = send(toPlayer = false) { put("type", "SET_VOLUME"); putJsonObject("volume") { put("muted", muted) } }

    private fun control(what: JsonObjectBuilder.() -> Unit) {
        val session = media?.session ?: return
        send(toPlayer = true) { what(); put("mediaSessionId", session) }
    }

    // Messages

    private fun send(toPlayer: Boolean, what: JsonObjectBuilder.() -> Unit): Int {
        val id = ++lastRequest
        val text = buildJsonObject { what(); put("requestId", id) }.toString()
        if (!toPlayer) channel.send(text, CastMessage.RECEIVER, CastChannel.DEVICE) else player?.let { channel.send(text, CastMessage.MEDIA, it.transport) }
        return id
    }

    private suspend fun ask(toPlayer: Boolean, what: JsonObjectBuilder.() -> Unit): JsonObject {
        if (isOver) throw CastError.Unreachable()
        val id = send(toPlayer, what)
        val answer = CompletableDeferred<JsonObject>().also { waiting[id] = it }
        try { return withTimeout(ANSWER_MS) { answer.await() } } catch (_: TimeoutCancellationException) { throw CastError.Unreachable() } finally { waiting -= id }
    }

    private fun heard(message: CastMessage) {
        val json = runCatching { Json.parseToJsonElement(message.payload) }.getOrNull() as? JsonObject ?: return
        val type = json["type"].text ?: return
        when (type) {
            "RECEIVER_STATUS" -> {
                val status = CastReceiver.of(json)
                status.volume?.let { if (it != volume) { volume = it; onVolume(it) } }
                if (player != null && status.app?.session != player?.session) end(Ending.PLAYER_CLOSED)
            }
            "MEDIA_STATUS" -> ((json["status"] as? JsonArray)?.firstOrNull() as? JsonObject)?.let { status ->
                CastStatus.of(status, media, clock())?.takeIf { it.session != leaving }?.let { media = it; onMedia(it) }
            }
            "CLOSE" -> if (message.source == player?.transport) end(Ending.PLAYER_CLOSED)
        }
        // 0 marks a status the TV sent by itself; LAUNCH_STATUS only says the player is on its way.
        if (type != "LAUNCH_STATUS") json["requestId"].int?.let { waiting[it]?.complete(json) }
    }

    private fun end(how: Ending) {
        if (isOver) return
        isOver = true
        player = null
        channel.close()
        failWaiting()
        onEnded(how)
    }

    private fun failWaiting() { waiting.values.toList().forEach { it.completeExceptionally(CastError.Unreachable()) } }

    companion object {
        /** Google's own player, present on every device; it needs no account and no registration. */
        const val PLAYER = "CC1AD845"
        private const val ANSWER_MS = 15_000L
    }
}
