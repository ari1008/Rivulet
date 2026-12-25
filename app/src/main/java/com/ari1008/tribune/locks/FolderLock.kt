// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.locks

import android.content.SharedPreferences
import androidx.core.content.edit
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class LockedFolders(val folders: Set<String> = emptySet(), val isOpen: Boolean = false) {
    /** Those out of sight now. */
    val hidden: Set<String> get() = if (isOpen) emptySet() else folders
}

/**
 * Folders the person puts behind a code. While they are locked their channels are out of every page, list and search. One
 * code opens them all until the app is left. It is not the code of pornography.
 */
class FolderLock(private val saved: SharedPreferences, private val code: LockCode) {
    // Without a code (a device restored without its keys) nothing could open them, so none is hidden.
    private val _state = MutableStateFlow(LockedFolders(if (code.isChosen) saved.getStringSet("folders", null).orEmpty().toSet() else emptySet()))
    val state: StateFlow<LockedFolders> = _state.asStateFlow()

    /** A first folder needs a code to be chosen. */
    val needsCode: Boolean get() = _state.value.folders.isEmpty() || !code.isChosen

    /** Behind the code already chosen, or behind [newCode]. */
    @Synchronized fun lock(folder: String, newCode: String? = null): Boolean {
        if (newCode != null) { if (!needsCode || !code.choose(newCode)) return false } else if (needsCode) return false
        save(LockedFolders(_state.value.folders + folder, _state.value.isOpen && newCode == null))
        return true
    }

    /** Only while they are open. */
    @Synchronized fun unlock(folder: String) { if (_state.value.isOpen) drop(setOf(folder)) }

    @Synchronized fun open(typed: String, now: Long = System.currentTimeMillis()): LockCode.Attempt {
        if (needsCode) return LockCode.Attempt.Wrong
        return code.attempt(typed, now).also { if (it == LockCode.Attempt.Opened) _state.value = _state.value.copy(isOpen = true) }
    }

    fun changeCode(new: String): Boolean = _state.value.isOpen && code.choose(new)
    @Synchronized fun shut() { _state.value = _state.value.copy(isOpen = false) }
    /** The subscription is gone: whoever adds it again has its login, the way back from a forgotten code. */
    @Synchronized fun forget() = drop(_state.value.folders)

    private fun drop(gone: Set<String>) {
        val left = _state.value.folders - gone
        if (left.isEmpty()) code.forget()
        save(LockedFolders(left, _state.value.isOpen && left.isNotEmpty()))
    }
    private fun save(new: LockedFolders) { saved.edit { putStringSet("folders", new.folders) }; _state.value = new }
}
