// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

import android.content.SharedPreferences
import androidx.core.content.edit
import com.ari1008.tribune.services.ServiceJson
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

/** One of the people sharing the app. */
@Serializable
data class Viewer(val id: String, val name: String) {
    val isFirst get() = id == FIRST
    /** What follows their keys. The first person has the plain ones, so nothing moves when a second one is added. */
    val suffix get() = if (isFirst) null else id

    companion object {
        const val FIRST = "first"
        fun key(base: String, viewer: String?) = if (viewer == null) base else "${base}_viewer_$viewer"
    }
}

/**
 * The people at home. Each has their own teams, favorite channels, lists, hidden scores, tracking accounts, and what
 * they watched of the subscription's films. What was watched on a server belongs to the server's own user.
 */
@Serializable
data class People(/** Empty until a second person is added; then the first person leads. */ val viewers: List<Viewer> = emptyList(), val activeId: String = Viewer.FIRST) {
    val active get() = viewers.firstOrNull { it.id == activeId }
    val suffix get() = active?.suffix
    val isShared get() = viewers.size > 1

    /** Null when the name is blank. The person already here becomes the first one, with all they had. */
    fun adding(name: String, me: String, id: String): People? {
        val clean = cleaned(name) ?: return null
        return copy(viewers = viewers.ifEmpty { listOf(Viewer(Viewer.FIRST, me)) } + Viewer(id, clean))
    }
    fun renaming(id: String, name: String): People { val clean = cleaned(name) ?: return this; return copy(viewers = viewers.map { if (it.id == id) it.copy(name = clean) else it }) }
    /** The first person stays. */
    fun without(id: String) = if (id == Viewer.FIRST) this else People(viewers.filter { it.id != id }, if (activeId == id) Viewer.FIRST else activeId)
    fun using(id: String) = if (viewers.any { it.id == id }) copy(activeId = id) else this
    private fun cleaned(name: String) = name.trim().take(30).ifEmpty { null }
}

class PeopleStore(private val saved: SharedPreferences, /** Makes every store read the new person's settings. */ private val switched: () -> Unit, private val forget: (String) -> Unit) {
    private val _state = MutableStateFlow(saved.getString(KEY, null)?.let { runCatching { ServiceJson.decodeFromString<People>(it) }.getOrNull() } ?: People())
    val state = _state.asStateFlow()
    private fun keep(people: People) {
        val before = _state.value
        if (people == before) return
        saved.edit { putString(KEY, ServiceJson.encodeToString(people)) }
        _state.value = people
        if (people.suffix != before.suffix) switched()
    }

    /** Adds a person and gives them the app. */
    fun add(name: String, me: String) { val id = UUID.randomUUID().toString().take(8); _state.value.adding(name, me, id)?.let { keep(it.using(id)) } }
    fun rename(id: String, name: String) = keep(_state.value.renaming(id, name))
    fun use(id: String) = keep(_state.value.using(id))
    /** Removes a person and all they had. */
    fun delete(id: String) { if (id == Viewer.FIRST) return; keep(_state.value.without(id)); forget(id) }

    companion object { const val KEY = "people" }
}
