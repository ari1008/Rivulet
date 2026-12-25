// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.ari1008.tribune.testCastDevices
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.net.Inet4Address
import java.net.InetAddress

/** A Chromecast, or a TV with Google Cast built in, found on the local network. */
data class CastDevice(val id: String, val name: String, val host: InetAddress, val port: Int) {
    companion object {
        /**
         * [record] is what the device says of itself: `id`, `fn` (its name), `ca` (what it can do). Null for speakers
         * without a picture, which could not show a film.
         */
        fun of(service: String, record: Map<String, String>, host: InetAddress, port: Int): CastDevice? {
            val abilities = record["ca"]?.toIntOrNull()
            if (abilities != null && abilities and SHOWS_VIDEO == 0) return null
            return CastDevice(record["id"] ?: service, record["fn"]?.ifEmpty { null } ?: service, host, port)
        }
        private const val SHOWS_VIDEO = 1
    }
}

/** Looks for Cast devices while someone could pick one. */
class CastBrowser(private val context: Context) {
    private val _devices = MutableStateFlow<List<CastDevice>>(emptyList())
    val devices = _devices.asStateFlow()

    private val manager by lazy { context.getSystemService(Context.NSD_SERVICE) as NsdManager }
    private val main = Handler(Looper.getMainLooper())
    private var search: Search? = null

    fun start() {
        if (search != null) return
        _devices.value = testCastDevices(context)
        search = Search().also { it.begin() }
    }

    fun stop() { search?.end(); search = null }

    private inner class Search : NsdManager.DiscoveryListener {
        private val found = LinkedHashMap<String, CastDevice>()
        /** Before Android 14 the system resolves one name at a time and refuses the others. */
        private val names = ArrayDeque<NsdServiceInfo>()
        private var resolving = false
        private var isOver = false
        /** Some phones leave the answers of the network aside unless asked. */
        private val radio = (context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager)?.createMulticastLock("tribune-cast")

        fun begin() {
            runCatching { radio?.acquire() }
            runCatching { manager.discoverServices("_googlecast._tcp", NsdManager.PROTOCOL_DNS_SD, this) }.onFailure { isOver = true; release() }
        }

        fun end() {
            if (isOver) return
            isOver = true
            runCatching { manager.stopServiceDiscovery(this) }
            release()
        }

        private fun release() { runCatching { if (radio?.isHeld == true) radio.release() } }

        override fun onServiceFound(service: NsdServiceInfo) { main.post { names += service; next() } }
        override fun onServiceLost(service: NsdServiceInfo) { main.post { found.remove(service.serviceName); show() } }
        override fun onDiscoveryStarted(type: String) = Unit
        override fun onDiscoveryStopped(type: String) = Unit
        override fun onStartDiscoveryFailed(type: String, code: Int) { main.post { isOver = true; release() } }
        override fun onStopDiscoveryFailed(type: String, code: Int) = Unit

        @Suppress("DEPRECATION") // What replaces it starts at Android 14.
        private fun next() {
            if (resolving || isOver) return
            val service = names.removeFirstOrNull() ?: return
            resolving = true
            val answer = object : NsdManager.ResolveListener {
                override fun onServiceResolved(info: NsdServiceInfo) { main.post { device(service.serviceName, info)?.let { found[service.serviceName] = it; show() }; resolving = false; next() } }
                override fun onResolveFailed(info: NsdServiceInfo, code: Int) { main.post { resolving = false; next() } }
            }
            runCatching { manager.resolveService(service, answer) }.onFailure { resolving = false }
        }

        @Suppress("DEPRECATION")
        private fun device(name: String, info: NsdServiceInfo): CastDevice? {
            val hosts = if (Build.VERSION.SDK_INT >= 34) info.hostAddresses else listOfNotNull(info.host)
            val host = hosts.firstOrNull { it is Inet4Address } ?: hosts.firstOrNull() ?: return null
            return CastDevice.of(name, info.attributes.mapValues { it.value?.decodeToString().orEmpty() }, host, info.port)
        }

        private fun show() {
            if (isOver) return
            _devices.value = (testCastDevices(context) + found.values).distinctBy { it.id }.sortedBy { it.name.lowercase() }
        }
    }
}
