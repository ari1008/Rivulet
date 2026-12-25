// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import kotlinx.serialization.json.addJsonObject

/** Why nothing plays on the TV, in the terms the screen explains. */
sealed class CastError : Exception() {
    class Unreachable : CastError()
    class CannotOpen : CastError()
    class CannotPlay : CastError()
    /** Only H.264 is read by every model. */
    class UnsupportedVideo : CastError()
}

/** What the TV is asked to play. Its address may hold a login or a token: never log it. */
class CastMedia(
    val address: String, val title: String, val subtitle: String?, val artwork: String?,
    val isLive: Boolean, val startMs: Long = 0, val durationMs: Long = 0,
) {
    /** The `LOAD` request, without its request id. */
    fun request(): JsonObject = buildJsonObject {
        put("type", "LOAD"); put("autoplay", true)
        putJsonObject("media") {
            put("contentId", address)
            put("contentType", "application/x-mpegURL")
            put("streamType", if (isLive) "LIVE" else "BUFFERED")
            putJsonObject("metadata") {
                put("metadataType", 0); put("title", title)
                if (subtitle != null) put("subtitle", subtitle)
                if (artwork != null) putJsonArray("images") { addJsonObject { put("url", artwork) } }
            }
            if (durationMs > 0 && !isLive) put("duration", durationMs / 1000.0)
        }
        if (startMs > 0 && !isLive) put("currentTime", startMs / 1000.0)
    }
}

/** The TV's last word on what it plays. */
data class CastStatus(
    val session: Int, val state: State, val idleReason: String?, val timeMs: Long, val rate: Double,
    /** Sent only when the media changes, so it is carried from one status to the next. */
    val durationMs: Long?, val receivedAt: Long,
) {
    enum class State { IDLE, PLAYING, PAUSED, BUFFERING, LOADING }

    /** A TV reports changes only, so the clock runs on from the last report. */
    fun position(now: Long): Long {
        if (state != State.PLAYING) return timeMs
        val at = timeMs + ((now - receivedAt).coerceAtLeast(0) * rate).toLong()
        return if (durationMs != null) at.coerceAtMost(durationMs.coerceAtLeast(timeMs)) else at
    }

    companion object {
        /** [previous] lends what this status leaves out for the same media. */
        fun of(json: JsonObject, previous: CastStatus?, now: Long): CastStatus? {
            val session = json["mediaSessionId"].int ?: return null
            val state = State.entries.firstOrNull { it.name == json["playerState"].text } ?: return null
            val before = previous?.takeIf { it.session == session }
            return CastStatus(
                session, state, json["idleReason"].text,
                json["currentTime"].seconds ?: before?.position(now) ?: 0, json["playbackRate"].number ?: before?.rate ?: 1.0,
                (json["media"] as? JsonObject)?.get("duration").seconds ?: before?.durationMs, now,
            )
        }
    }
}

data class CastVolume(
    val level: Float, val isMuted: Boolean,
    /** A device with a fixed volume leaves it to the TV's own remote. */
    val canChange: Boolean,
)

/** The parts of `RECEIVER_STATUS` the app reads: the player open on the TV, and the sound. */
data class CastReceiver(val app: App?, val volume: CastVolume?) {
    data class App(val id: String, val session: String, val transport: String)

    companion object {
        fun of(json: JsonObject): CastReceiver {
            val status = json["status"] as? JsonObject
            val app = ((status?.get("applications") as? JsonArray)?.firstOrNull() as? JsonObject)?.let {
                App(it["appId"].text ?: return@let null, it["sessionId"].text ?: return@let null, it["transportId"].text ?: return@let null)
            }
            val volume = (status?.get("volume") as? JsonObject)?.let {
                CastVolume(it["level"].number?.toFloat() ?: return@let null, (it["muted"] as? JsonPrimitive)?.booleanOrNull ?: false, it["controlType"].text != "fixed")
            }
            return CastReceiver(app, volume)
        }
    }
}

internal val JsonElement?.text get() = (this as? JsonPrimitive)?.contentOrNull
internal val JsonElement?.int get() = (this as? JsonPrimitive)?.intOrNull
private val JsonElement?.number get() = (this as? JsonPrimitive)?.doubleOrNull
private val JsonElement?.seconds: Long? get() = number?.takeIf { it.isFinite() }?.let { (it * 1000).toLong() }
