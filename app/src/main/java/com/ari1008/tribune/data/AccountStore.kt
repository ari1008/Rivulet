// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.people.Viewer
import android.content.Context
import android.os.Build
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.edit
import kotlinx.serialization.encodeToString
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Text kept on the device, encrypted with a key that never leaves the Android Keystore. */
class Vault(context: Context) {
    private val saved = context.getSharedPreferences("vault", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }

    fun write(name: String, text: String?) {
        if (text == null) return saved.edit { remove(name) }
        val cipher = Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, key()) }
        val sealed = cipher.iv + cipher.doFinal(text.toByteArray())
        saved.edit { putString(name, Base64.encodeToString(sealed, Base64.NO_WRAP)) }
    }

    fun names(): Set<String> = saved.all.keys.toSet()
    /** Waits until everything is on the disk: the app is about to stop. */
    @Suppress("ApplySharedPref") fun flush() { saved.edit().commit() }

    /** Null when nothing was kept, or when the system lost the key: the person signs in again. */
    fun read(name: String): String? {
        val sealed = Base64.decode(saved.getString(name, null) ?: return null, Base64.NO_WRAP)
        return try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, sealed, 0, IV_SIZE))
            String(cipher.doFinal(sealed, IV_SIZE, sealed.size - IV_SIZE))
        } catch (_: GeneralSecurityException) {
            null
        }
    }

    private companion object {
        const val ALIAS = "tribune"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_SIZE = 12
    }
}

class AccountStore(private val vault: Vault) {
    /** Before there could be several servers, the only one was kept alone. */
    fun load(): SignedIn = vault.read("servers")?.let { runCatching { EmbyJson.decodeFromString<SignedIn>(it) }.getOrNull() }
        ?: vault.read("emby")?.let { runCatching { EmbyJson.decodeFromString<Account>(it) }.getOrNull() }?.let { SignedIn().with(it) } ?: SignedIn()
    fun save(all: SignedIn) { vault.write("servers", EmbyJson.encodeToString(all)); vault.write("emby", null) }

    /** The server users of one person, in place of the first person's; none for the first person. */
    fun own(who: String?): List<Account> = who?.let { vault.read(Viewer.key("servers", it)) }?.let { runCatching { EmbyJson.decodeFromString<List<Account>>(it) }.getOrNull() }.orEmpty()
    fun keepOwn(who: String, accounts: List<Account>) = vault.write(Viewer.key("servers", who), if (accounts.isEmpty()) null else EmbyJson.encodeToString(accounts))
}

/** An id of this install, not of the hardware, and the name the person gave the device. */
fun thisDevice(context: Context): Device {
    val saved = context.getSharedPreferences("device", Context.MODE_PRIVATE)
    val id = saved.getString("id", null) ?: UUID.randomUUID().toString().also { saved.edit { putString("id", it) } }
    val given = if (Build.VERSION.SDK_INT >= 25) Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) else null
    return Device(id, given?.takeIf { it.isNotBlank() } ?: Build.MODEL)
}
