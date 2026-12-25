// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import android.annotation.SuppressLint
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.DataInputStream
import java.io.IOException
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509TrustManager

/** The encrypted connection to a Cast device: messages out, messages in, and a heartbeat both ways. Heard on [scope]'s own thread. */
class CastChannel(private val host: InetAddress, private val port: Int, private val scope: CoroutineScope) {
    var onMessage: (CastMessage) -> Unit = {}
    /** Called once, when an open connection ends without [close]. */
    var onLost: () -> Unit = {}

    @Volatile private var socket: Socket? = null
    @Volatile private var isOpen = false
    private val home = scope.coroutineContext.minusKey(Job)
    private val outbox = Channel<CastMessage>(Channel.UNLIMITED)

    /** This device's address on the network it shares with the TV, for what the TV fetches from here. */
    val localAddress: String? get() = (socket?.localAddress as? Inet4Address)?.hostAddress

    suspend fun open() {
        val secure = withContext(Dispatchers.IO) {
            val plain = Socket()
            try {
                plain.connect(InetSocketAddress(host, port), CONNECT_MS)
                // A silent device is taken for gone: it answers a heartbeat every five seconds.
                plain.soTimeout = SILENCE_MS
                (trustingContext.socketFactory.createSocket(plain, host.hostAddress, port, true) as SSLSocket).apply { startHandshake() }
            } catch (_: IOException) { runCatching { plain.close() }; throw CastError.Unreachable() }
        }
        socket = secure
        isOpen = true
        scope.launch(Dispatchers.IO) {
            try {
                val input = DataInputStream(secure.inputStream.buffered())
                while (isActive) { val message = CastMessage.read(input); withContext(home) { heard(message) } }
            } catch (_: IOException) { withContext(home) { lose() } }
        }
        scope.launch(Dispatchers.IO) {
            try { for (message in outbox) { secure.outputStream.write(message.framed()); secure.outputStream.flush() } } catch (_: IOException) { }
            // Also where a wanted end leads: the last request has left by now.
            runCatching { secure.close() }
        }
        scope.launch { while (isOpen) { delay(HEARTBEAT_MS); if (isOpen) send(PING, CastMessage.HEARTBEAT, DEVICE) } }
        connect(DEVICE)
    }

    /** Opens a conversation with the device or with the player it runs. */
    fun connect(to: String) = send("""{"type":"CONNECT","origin":{}}""", CastMessage.CONNECTION, to)

    fun send(payload: String, namespace: String, to: String) { outbox.trySend(CastMessage(SENDER, to, namespace, payload)) }

    fun close() { isOpen = false; outbox.close() }

    private fun heard(message: CastMessage) {
        if (!isOpen) return
        if (message.namespace != CastMessage.HEARTBEAT) return onMessage(message)
        if ("PING" in message.payload) send("""{"type":"PONG"}""", CastMessage.HEARTBEAT, message.source)
    }

    private fun lose() { if (isOpen) { close(); onLost() } }

    companion object {
        /** This app's end of every conversation. */
        private const val SENDER = "sender-0"
        /** The device itself, as opposed to the player it opens. */
        const val DEVICE = "receiver-0"
        private const val PING = """{"type":"PING"}"""
        private const val CONNECT_MS = 8_000
        private const val HEARTBEAT_MS = 5_000L
        private const val SILENCE_MS = 20_000

        /** Every Cast device signs its own certificate, so there is no authority to check it against. Used for nothing else. */
        private val trustingContext: SSLContext by lazy {
            @SuppressLint("CustomX509TrustManager", "TrustAllX509TrustManager")
            val anyone = object : X509TrustManager {
                override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) = Unit
                override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) = Unit
                override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
            }
            SSLContext.getInstance("TLS").apply { init(null, arrayOf(anyone), null) }
        }
    }
}
