// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** A subscription often allows one stream. What is watched takes it, and downloads give it up. */
class SubscriptionLine {
    private val holders = HashSet<Any>()
    private val _isTaken = MutableStateFlow(false)
    val isTaken: StateFlow<Boolean> = _isTaken.asStateFlow()

    fun take(who: Any) { holders += who; _isTaken.value = true }
    fun release(who: Any) { holders -= who; _isTaken.value = holders.isNotEmpty() }
}
