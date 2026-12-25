// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.services

import com.ari1008.tribune.data.Vault
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/** The services that ask for nothing but a key. */
enum class KeyedService(val title: String, /** Where the person finds the key. */ val page: String) {
    MDBLIST("MDBList", "https://mdblist.com/preferences/"), TMDB("TMDB", "https://www.themoviedb.org/settings/api"),
}

/** The person's own keys, encrypted on this device. */
class ServiceKeys(private val vault: Vault, private val http: ServiceHttp) {
    private val _keys = MutableStateFlow(KeyedService.entries.mapNotNull { s -> vault.read(name(s))?.let { s to it } }.toMap())
    val keys = _keys.asStateFlow()

    val mdbList: MdbList? get() = keys.value[KeyedService.MDBLIST]?.let { MdbList(it, http) }
    val tmdb: TmdbClient? get() = keys.value[KeyedService.TMDB]?.let { TmdbClient(it, http) }

    /** Kept once the service has accepted it. */
    suspend fun connect(service: KeyedService, typed: String) {
        val key = typed.filterNot { it.isWhitespace() }
        when (service) { KeyedService.MDBLIST -> MdbList(key, http).check(); KeyedService.TMDB -> TmdbClient(key, http).check() }
        vault.write(name(service), key)
        _keys.value += service to key
    }
    fun disconnect(service: KeyedService) { vault.write(name(service), null); _keys.value -= service }
    private fun name(service: KeyedService) = "service.${service.name}"
}
