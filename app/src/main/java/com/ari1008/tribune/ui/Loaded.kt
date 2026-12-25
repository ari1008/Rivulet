// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.data.EmbyServer
import kotlinx.coroutines.CancellationException

/** What a page asked the server for. A page seen before keeps showing what it had, even if asking again fails. */
@Stable
class Loaded<T : Any>(first: T?) {
    var value by mutableStateOf(first); internal set
    var error by mutableStateOf<Throwable?>(null); internal set
    internal var tries by mutableIntStateOf(0)
    fun retry() { error = null; tries++ }
}

@Suppress("UNCHECKED_CAST")
@Composable
fun <T : Any> rememberLoaded(server: EmbyServer, key: String, load: suspend () -> T): Loaded<T> {
    val loaded = remember(server, key) { Loaded(server.remembered[key] as T?) }
    val changes by server.changes.collectAsStateWithLifecycle()
    LaunchedEffect(loaded, loaded.tries, changes) {
        try {
            loaded.value = load().also { server.remembered.put(key, it) }
            loaded.error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            loaded.error = e
        }
    }
    return loaded
}
