// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.transfer

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit
import com.ari1008.tribune.data.Vault
import com.ari1008.tribune.people.PeopleStore
import com.ari1008.tribune.services.ServiceJson
import com.ari1008.tribune.tracking.TrackingHub
import java.io.File
import kotlinx.serialization.Serializable

/**
 * What goes from a device to another: what the person chose and, if they want, their sign-ins. Never the films, what the
 * servers can say again, nor what belongs to a device. Trakt and Simkl stay behind: their keys serve a single device.
 */
@Serializable
data class Belongings(val settings: Map<String, Map<String, Value>> = emptyMap(), /** Null when the sign-ins were left out. */ val signIns: Map<String, String>? = null, val files: Map<String, String> = emptyMap()) {
    /** One saved setting, of the few kinds the app saves. */
    @Serializable
    data class Value(val text: String? = null, val texts: Set<String>? = null, val flag: Boolean? = null) {
        companion object {
            @Suppress("UNCHECKED_CAST")
            fun of(raw: Any?): Value? = when (raw) { is String -> Value(text = raw); is Boolean -> Value(flag = raw); is Set<*> -> Value(texts = raw as Set<String>); else -> null }
        }
    }

    companion object {
        /** The files of settings, and what may leave each. */
        private val SETTINGS: Map<String, (String) -> Boolean> = mapOf(
            "sport" to { key -> key.startsWith("follows") || key.startsWith("scores") },
            "live" to { key -> key == "choices" || key.startsWith("favorites") || key.startsWith("lists") },
            "people" to { key -> key == PeopleStore.KEY },
            "adult" to { true }, "folderLock" to { true }, "films" to { key -> key == "on" },
        )
        private val TRACKING = Regex("tracking(_viewer_[0-9a-f-]{8})?\\.json")
        internal fun mayLeave(file: String, key: String) = SETTINGS[file]?.invoke(key) == true
        internal fun isSignIn(name: String) = !name.startsWith("tracking.")
        /** Without the accounts, which do not come along. */
        internal fun withoutAccounts(tracking: String): String? = runCatching { ServiceJson.decodeFromString<TrackingHub.State>(tracking) }.getOrNull()
            ?.let { ServiceJson.encodeToString(TrackingHub.State.serializer(), it.copy(clients = emptyMap(), pending = emptyList(), expired = emptySet())) }

        /**
         * Another device uses the same sign-ins: leaving a server from here must not close it over there. A sign-in made
         * later on this device is then left open on the server too, which is the lesser harm.
         */
        fun isShared(context: Context) = context.settings("device").getBoolean("shared", false)
        fun share(context: Context) = context.settings("device").edit(commit = true) { putBoolean("shared", true) }

        private fun Context.settings(name: String): SharedPreferences = getSharedPreferences(name, Context.MODE_PRIVATE)

        fun gather(context: Context, vault: Vault, withSignIns: Boolean) = Belongings(
            SETTINGS.keys.associateWith { file -> context.settings(file).all.filterKeys { mayLeave(file, it) }.mapNotNull { (key, raw) -> Value.of(raw)?.let { key to it } }.toMap() },
            if (withSignIns) vault.names().filter(::isSignIn).mapNotNull { name -> vault.read(name)?.let { name to it } }.toMap() else null,
            context.filesDir.listFiles().orEmpty().filter { TRACKING.matches(it.name) }.mapNotNull { file -> runCatching { withoutAccounts(file.readText()) }.getOrNull()?.let { file.name to it } }.toMap(),
        )

        /** Takes the place of what this device had. The app has to start again after it. */
        @Suppress("ApplySharedPref")
        fun install(context: Context, vault: Vault, new: Belongings) {
            for (file in SETTINGS.keys) context.settings(file).edit().apply {
                context.settings(file).all.keys.filter { mayLeave(file, it) }.forEach(::remove)
                for ((key, value) in new.settings[file].orEmpty()) if (mayLeave(file, key)) {
                    value.text?.let { putString(key, it) }; value.texts?.let { putStringSet(key, it) }; value.flag?.let { putBoolean(key, it) }
                }
            }.commit()
            new.signIns?.let { given ->
                vault.names().filter { isSignIn(it) && it !in given }.forEach { vault.write(it, null) }
                for ((name, text) in given) if (isSignIn(name)) vault.write(name, text)
                share(context)
                // The channels and films of another subscription would be shown until the next reading.
                context.settings("live").edit().remove("listRead").commit()
            }
            for ((name, text) in new.files) if (TRACKING.matches(name)) withoutAccounts(text)?.let { File(context.filesDir, name).writeText(it) }
            vault.flush()
        }
    }
}
