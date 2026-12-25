// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** What a server is told of what plays, here or on another screen. It writes the resume point and the watched mark from this alone. */
class EmbyReports(private val scope: CoroutineScope, private val server: MediaServer) {
    private var started: String? = null
    private var last = 0L
    private val turn = Mutex()

    /** One after the other: a server that hears "stopped" before the last position keeps the wrong one. */
    private fun send(what: suspend () -> Unit) {
        scope.launch(start = CoroutineStart.UNDISPATCHED) { turn.withLock { runCatching { what() } } }
    }

    fun start(report: PlaybackReport) {
        if (started == report.playSessionId) return
        started = report.playSessionId
        last = System.currentTimeMillis()
        send { server.report(PlaybackEvent.STARTED, report) }
    }

    /** Played, paused or moved. */
    fun now(report: PlaybackReport) {
        if (started != report.playSessionId) return
        last = System.currentTimeMillis()
        send { server.report(PlaybackEvent.PROGRESS, report) }
    }

    fun tick(report: PlaybackReport) { if (System.currentTimeMillis() - last >= EVERY_MS) now(report) }

    /** [conversion] is the session of a conversion that nobody reads any more. A song that ends changes nothing on the pages. */
    fun stop(report: PlaybackReport?, conversion: String?, tellsPages: Boolean = true) {
        val wasHeard = report != null && started == report.playSessionId
        if (report != null) started = null
        send {
            if (wasHeard) {
                runCatching { server.report(PlaybackEvent.STOPPED, report!!) }
                if (tellsPages) server.changed()
            }
            if (conversion != null) runCatching { server.stopConversion(conversion) }
        }
    }

    private companion object { const val EVERY_MS = 10_000L }
}
