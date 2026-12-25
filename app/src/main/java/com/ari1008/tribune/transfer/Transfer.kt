// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.transfer

import android.content.Context
import android.content.Intent
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import com.ari1008.tribune.MainActivity
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.thisDevice
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.services.ServiceJson
import java.io.IOException
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import kotlin.system.exitProcess
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString

/** A device of the home that waits for settings. */
data class NearDevice(val name: String, val host: String, val port: Int)

sealed interface TransferState {
    data object Idle : TransferState
    /** The receiver waits, at an address to type where the network hides it. */
    data class Waiting(val address: String?) : TransferState
    data object Connecting : TransferState
    /** Both screens must show the same digits. */
    data class Checking(val code: String, val other: String) : TransferState
    data class Moving(val other: String) : TransferState
    data class Done(val other: String) : TransferState
    data class Failed(val error: ServiceError) : TransferState
}

/** Gives this device's settings to another one of the home, or takes them. Lives as long as its page. */
class Transfer(private val app: TribuneApp, private val scope: CoroutineScope) {
    private val _state = MutableStateFlow<TransferState>(TransferState.Idle)
    val state = _state.asStateFlow()
    private var work: Job? = null
    private var open: AutoCloseable? = null
    private var answer = CompletableDeferred<Boolean>()
    private val name = thisDevice(app).name

    /** The person compared the digits. */
    fun answer(isSame: Boolean) { answer.complete(isSame) }
    /** The network calls do not hear a cancellation: closing the socket ends them. */
    fun stop() { work?.cancel(); work = null; close(); _state.value = TransferState.Idle }
    private fun close() { open?.let { runCatching { it.close() } }; open = null }

    private fun start(what: suspend CoroutineScope.() -> Unit) {
        stop()
        answer = CompletableDeferred()
        work = scope.launch(Dispatchers.IO) {
            try { what() } catch (e: CancellationException) { throw e } catch (_: Exception) {
                ensureActive()
                _state.value = TransferState.Failed(ServiceError.Explained(R.string.transfer_failed))
            } finally { if (work?.isActive == true) close() }
        }
    }

    fun receive() = start {
        val waiting = ServerSocket(0).also { open = it }
        val sign = Sign(app, name, waiting.localPort)
        val socket = try {
            _state.value = TransferState.Waiting(homeAddress()?.let { "$it:${waiting.localPort}" })
            waiting.accept()
        } finally { sign.close(); waiting.close() }
        open = socket
        ensureActive()
        socket.soTimeout = PATIENCE_MS
        val link = SealedLink.receiver(socket.getInputStream(), socket.getOutputStream(), name)
        _state.value = TransferState.Checking(link.code, link.name)
        if (!answer.await()) { _state.value = TransferState.Idle; return@start }
        _state.value = TransferState.Moving(link.name)
        val given = ServiceJson.decodeFromString<Belongings>(link.receive().decodeToString())
        Belongings.install(app, app.vault, given)
        link.send(OK)
        _state.value = TransferState.Done(link.name)
    }

    fun send(to: NearDevice, withSignIns: Boolean) = start {
        _state.value = TransferState.Connecting
        val socket = Socket().also { open = it }
        socket.connect(InetSocketAddress(to.host, to.port), 8_000)
        socket.soTimeout = 15_000
        val link = SealedLink.sender(socket.getInputStream(), socket.getOutputStream(), name)
        _state.value = TransferState.Checking(link.code, link.name)
        if (!answer.await()) { _state.value = TransferState.Idle; return@start }
        _state.value = TransferState.Moving(link.name)
        if (withSignIns) Belongings.share(app)
        link.send(ServiceJson.encodeToString(Belongings.gather(app, app.vault, withSignIns)).toByteArray())
        // The other person may still be looking at the digits.
        socket.soTimeout = PATIENCE_MS
        if (!link.receive().contentEquals(OK)) throw IOException("answer")
        _state.value = TransferState.Done(link.name)
    }

    companion object {
        private const val PATIENCE_MS = 5 * 60_000
        private val OK = "ok".toByteArray()

        /** "192.168.1.20:41234", as the other screen shows it. */
        fun typed(address: String): NearDevice? {
            val clean = address.trim(); val port = clean.substringAfterLast(':', "").toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
            return NearDevice(clean, clean.substringBeforeLast(':').ifEmpty { return null }, port)
        }
        private fun homeAddress(): String? = runCatching { NetworkInterface.getNetworkInterfaces().asSequence().filter { it.isUp && !it.isLoopback }.flatMap { it.inetAddresses.asSequence() }.firstOrNull { it is Inet4Address && it.isSiteLocalAddress }?.hostAddress }.getOrNull()

        /** What every part of the app has read is of before: it starts again. */
        fun restart(context: Context): Nothing {
            context.startActivity(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
            exitProcess(0)
        }
    }
}

private const val SERVICE = "_tribune-move._tcp."

/** Says on the home network that this device waits. */
private class Sign(context: Context, name: String, port: Int) : NsdManager.RegistrationListener, AutoCloseable {
    private val manager = context.getSystemService(Context.NSD_SERVICE) as? NsdManager
    init { runCatching { manager?.registerService(NsdServiceInfo().apply { serviceName = name.take(40); serviceType = SERVICE; setPort(port) }, NsdManager.PROTOCOL_DNS_SD, this) } }
    override fun close() { runCatching { manager?.unregisterService(this) } }
    override fun onServiceRegistered(info: NsdServiceInfo) = Unit
    override fun onServiceUnregistered(info: NsdServiceInfo) = Unit
    override fun onRegistrationFailed(info: NsdServiceInfo, code: Int) = Unit
    override fun onUnregistrationFailed(info: NsdServiceInfo, code: Int) = Unit
}

/** Finds the devices that wait. Before Android 14 the system resolves one name at a time and refuses the others. */
class NearDevices(context: Context) : NsdManager.DiscoveryListener, AutoCloseable {
    private val manager = context.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private val main = Handler(Looper.getMainLooper())
    private val _found = MutableStateFlow<List<NearDevice>>(emptyList())
    val found = _found.asStateFlow()
    private val names = ArrayDeque<NsdServiceInfo>()
    private var isResolving = false
    init { runCatching { manager?.discoverServices(SERVICE, NsdManager.PROTOCOL_DNS_SD, this) } }
    override fun close() { runCatching { manager?.stopServiceDiscovery(this) } }

    override fun onServiceFound(info: NsdServiceInfo) { main.post { names += info; resolve() } }
    override fun onServiceLost(info: NsdServiceInfo) { main.post { _found.value = _found.value.filter { it.name != info.serviceName } } }
    @Suppress("DEPRECATION")
    private fun resolve() {
        if (isResolving) return
        val next = names.removeFirstOrNull() ?: return
        isResolving = true
        fun over(device: NearDevice?) = main.post { isResolving = false; if (device != null) _found.value = _found.value.filter { it.name != device.name } + device; resolve() }
        runCatching {
            manager?.resolveService(next, object : NsdManager.ResolveListener {
                override fun onServiceResolved(info: NsdServiceInfo) { over(info.host?.hostAddress?.let { NearDevice(info.serviceName, it, info.port) }) }
                override fun onResolveFailed(info: NsdServiceInfo, code: Int) { over(null) }
            })
        }.onFailure { over(null) }
    }
    override fun onDiscoveryStarted(type: String) = Unit
    override fun onDiscoveryStopped(type: String) = Unit
    override fun onStartDiscoveryFailed(type: String, code: Int) = Unit
    override fun onStopDiscoveryFailed(type: String, code: Int) = Unit
}
