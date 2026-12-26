// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withTimeoutOrNull

/** A subscription often allows one stream. What is watched takes it, and downloads give it up. */
class SubscriptionLine {
    private val holders = MutableStateFlow(emptySet<Any>())
    private val _isTaken = MutableStateFlow(false)
    val isTaken: StateFlow<Boolean> = _isTaken.asStateFlow()

    @Volatile private var usedAt = Long.MIN_VALUE / 2
    /** This device just used a stream, or gives one up: a panel counts it for some time still. */
    fun touch(now: Long = System.currentTimeMillis()) { usedAt = now }
    /** Whether a stream the panel counts now may be this device's own. */
    fun isOurs(now: Long = System.currentTimeMillis()) = _isTaken.value || now - usedAt < LINGERS_MS

    fun take(who: Any) { holders.update { it + who }; _isTaken.value = true }
    fun release(who: Any) { if (who in holders.value) touch(); holders.update { it - who }; _isTaken.value = holders.value.isNotEmpty() }

    /** Leaves whoever had the stream the time to close it, and the panel the time to notice: some lock out who comes too soon. */
    suspend fun takeAlone(who: Any) { take(who); withTimeoutOrNull(3_000) { holders.first { it == setOf(who) } }; delay(1_500) }

    private companion object { const val LINGERS_MS = 45_000L }
}
