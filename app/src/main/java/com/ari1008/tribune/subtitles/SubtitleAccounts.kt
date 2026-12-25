// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.subtitles

import com.ari1008.tribune.data.Vault
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** The person's own accounts with the subtitle services, encrypted on this device. */
class SubtitleAccounts(private val vault: Vault, private val http: SubtitleHttp) {
    /** The language asked for last, first. */
    var languages: List<String>
        get() = vault.read("subtitles.languages")?.split(',') ?: Languages.preferred()
        set(value) = vault.write("subtitles.languages", value.joinToString(","))
    private val _logins = MutableStateFlow(SubtitleService.entries.mapNotNull { service ->
        vault.read(name(service))?.let { text -> runCatching { service to Json.decodeFromString<SubtitleLogin>(text) }.getOrNull() }
    }.toMap())
    val logins = _logins.asStateFlow()

    /** The services a search can use now. */
    val sources: List<SubtitleSource> get() = SubtitleService.entries.mapNotNull { source(it, logins.value[it]) }

    /** Kept once the service has accepted it. */
    suspend fun connect(service: SubtitleService, key: String, name: String = "", password: String = "") {
        val login = SubtitleLogin(key.trim(), name.trim(), password)
        source(service, login)?.check()
        vault.write(name(service), Json.encodeToString(login))
        _logins.value += service to login
    }

    fun disconnect(service: SubtitleService) {
        vault.write(name(service), null)
        _logins.value -= service
    }

    private fun name(service: SubtitleService) = "subtitles.${service.name}"

    private fun source(service: SubtitleService, login: SubtitleLogin?): SubtitleSource? = when (service) {
        SubtitleService.SUBVAULT -> SubvaultSource(http)
        SubtitleService.SUBDL -> login?.let { SubDLSource(it, http) }
        SubtitleService.SUBSOURCE -> login?.let { SubSourceSource(it, http) }
        SubtitleService.OPENSUBTITLES -> login?.let { OpenSubtitlesSource(it, http) }
    }
}
