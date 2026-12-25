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
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.Slice
import com.ari1008.tribune.data.TitleSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.distinctUntilChanged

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
fun <T : Any> rememberLoaded(source: TitleSource, key: String, load: suspend () -> T): Loaded<T> {
    val loaded = remember(source, key) { Loaded(source.remembered[key] as T?) }
    val changes by source.changes.collectAsStateWithLifecycle()
    LaunchedEffect(loaded, loaded.tries, changes) {
        try {
            loaded.value = load().also { source.remembered.put(key, it) }
            loaded.error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // Gone, or shut behind the adult lock: what was known of it must go too.
            if (e is ServerError.NotFound) { loaded.value = null; source.remembered.remove(key) }
            loaded.error = e
        }
    }
    return loaded
}

/** A long list read page after page as it scrolls, however long it is. */
@Stable
class Listing<T : Any>(private val name: (T) -> String, private val load: suspend (start: Int) -> Slice<T>) {
    var items by mutableStateOf<List<T>>(emptyList()); private set
    var total by mutableIntStateOf(-1); private set
    var error by mutableStateOf<Throwable?>(null)
    internal var tries by mutableIntStateOf(0)
    private var asked = 0
    private var reading = false
    fun retry() { error = null; tries++ }
    /** One of them, changed here before the server says so. */
    fun replace(item: T) { items = items.map { if (name(it) == name(item)) item else it } }

    suspend fun more() {
        if (reading || (total >= 0 && asked >= total)) return
        reading = true
        try {
            val page = load(asked)
            asked += page.items.size
            // Something added meanwhile shifts the pages: the same one could come twice.
            items = (items + page.items).distinctBy(name)
            total = if (page.items.isEmpty()) asked else page.total
            error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e
        } finally {
            reading = false
        }
    }
}

/** [last] is the last item on the screen: the next page is asked for before the end is reached. */
@Suppress("UNCHECKED_CAST")
@Composable
fun <T : Any> rememberListing(source: TitleSource, key: String, name: (T) -> String, last: () -> Int, load: suspend (start: Int) -> Slice<T>): Listing<T> {
    val listing = remember(source, key) { (source.remembered[key] as? Listing<T>) ?: Listing(name, load).also { source.remembered.put(key, it) } }
    LaunchedEffect(listing, listing.tries) {
        snapshotFlow { last() to listing.items.size }.distinctUntilChanged().collect { (last, count) -> if (last >= count - 24 && listing.error == null) listing.more() }
    }
    return listing
}

/** What there is to say while a list has nothing to show. */
@Composable
fun ListingFrame(listing: Listing<*>, content: @Composable () -> Unit) = when {
    listing.items.isNotEmpty() -> content()
    listing.total == 0 -> Message(stringResource(R.string.empty_library))
    listing.error != null -> Message(explain(listing.error!!), action = stringResource(R.string.retry), onAction = listing::retry)
    else -> Waiting()
}
