// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.locks

import com.ari1008.tribune.data.Vault

/** The digits a lock asks for, kept encrypted on this device, and the wait after too many wrong ones. */
class LockCode(private val read: () -> String?, private val write: (String?) -> Unit) {
    constructor(vault: Vault, name: String) : this({ vault.read(name) }, { vault.write(name, it) })

    sealed interface Attempt {
        data object Opened : Attempt
        data object Wrong : Attempt
        /** Too many wrong codes: none is read before then. */
        data class TooSoon(val until: Long) : Attempt
    }

    private var wrong = 0
    private var waitsUntil = 0L

    val isChosen: Boolean get() = read() != null

    fun choose(code: String): Boolean {
        if (!isValid(code)) return false
        write(code)
        return true
    }

    fun forget() = write(null)

    fun attempt(code: String, now: Long): Attempt {
        if (now < waitsUntil) return Attempt.TooSoon(waitsUntil)
        if (code == read()) { wrong = 0; return Attempt.Opened }
        if (++wrong < FREE_TRIES) return Attempt.Wrong
        waitsUntil = now + WAIT_MS
        return Attempt.TooSoon(waitsUntil)
    }

    companion object {
        const val FREE_TRIES = 5
        const val WAIT_MS = 60_000L
        fun isValid(code: String) = code.length in 4..8 && code.all { it in '0'..'9' }
    }
}
