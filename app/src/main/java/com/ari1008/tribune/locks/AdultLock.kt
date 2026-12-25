// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.locks

import android.content.SharedPreferences
import androidx.core.content.edit
import com.ari1008.tribune.live.AdultContent
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** How many titles a folder holds, and how many of them the panel marks as pornography. */
data class FolderCount(val all: Int, val adult: Int)

data class AdultFound(
    val folders: Set<String> = emptySet(),
    /** Folders with a few such titles among others. */
    val mixed: Set<String> = emptySet(),
) {
    companion object {
        /** A folder is adult by its name, or when half of it is marked. */
        fun of(counts: Map<String, FolderCount>): AdultFound {
            val folders = HashSet<String>()
            val mixed = HashSet<String>()
            for ((name, count) in counts) {
                if (AdultContent.isNamed(name) || (count.adult > 0 && count.adult * 2 >= count.all)) folders += name
                else if (count.adult > 0) mixed += name
            }
            return AdultFound(folders, mixed)
        }
    }
}

/** What the lock hides. A folder of one name is one folder, among channels, films and series. */
data class AdultShield(val isOpen: Boolean = false, val folders: Set<String> = emptySet(), val cleared: Set<String> = emptySet()) {
    /** A title marked adult is hidden in any folder, but for those the viewer cleared. */
    fun hides(titleFolders: List<String>, isAdult: Boolean): Boolean =
        !isOpen && (titleFolders.any { it in folders } || (isAdult && titleFolders.none { it in cleared }))
}

/**
 * Keeps the pornography of the subscription out of every page, list and search, from the start and until its own code is
 * typed. Everything else stays in sight, whatever its age rating. Its choices and its code belong to this device.
 */
class AdultLock(private val saved: SharedPreferences, private val code: LockCode) {
    private var found = mapOf<String, AdultFound>()
    private var adult = saved.getStringSet("adult", null).orEmpty().toSet()
    private var cleared = saved.getStringSet("cleared", null).orEmpty().toSet()
    private var isOpen = false

    private val _shield = MutableStateFlow(AdultShield(folders = adult, cleared = cleared))
    val shield: StateFlow<AdultShield> = _shield.asStateFlow()

    private val _locksSomething = MutableStateFlow(false)
    val locksSomething: StateFlow<Boolean> = _locksSomething.asStateFlow()

    /** What was found in the channels, or in the films and series. */
    @Synchronized fun note(content: AdultFound, from: String) {
        if (found[from] == content) return
        found = found + (from to content)
        update()
    }

    @Synchronized private fun update() {
        val folders = (found.values.flatMapTo(HashSet()) { it.folders } + adult) - cleared
        val mixed = found.values.flatMapTo(HashSet()) { it.mixed } - cleared
        _locksSomething.value = folders.isNotEmpty() || mixed.isNotEmpty() || cleared.isNotEmpty()
        _shield.value = AdultShield(isOpen, folders, cleared)
    }

    /** Only while open: letting a folder out must need the code, and one shut away by mistake could not be found again. */
    @Synchronized fun choose(folder: String, isAdult: Boolean) {
        if (!isOpen) return
        val looksAdult = found.values.any { folder in it.folders }
        val looksMixed = found.values.any { folder in it.mixed }
        adult = if (isAdult && !looksAdult) adult + folder else adult - folder
        cleared = if (!isAdult && (looksAdult || looksMixed)) cleared + folder else cleared - folder
        saved.edit { putStringSet("adult", adult); putStringSet("cleared", cleared) }
        update()
    }

    /** Nobody chose a code yet: all stays hidden until someone does. */
    val needsCode: Boolean get() = !code.isChosen

    /** Chooses the first code, and opens the lock to whoever did. */
    @Synchronized fun create(new: String): Boolean {
        if (!needsCode || !code.choose(new)) return false
        isOpen = true
        update()
        return true
    }

    @Synchronized fun open(typed: String, now: Long = System.currentTimeMillis()): LockCode.Attempt {
        if (needsCode) return LockCode.Attempt.Wrong
        return code.attempt(typed, now).also { if (it == LockCode.Attempt.Opened) { isOpen = true; update() } }
    }

    fun changeCode(new: String): Boolean = isOpen && code.choose(new)

    @Synchronized fun shut() {
        if (!isOpen) return
        isOpen = false
        update()
    }

    /** The subscription is gone, and the code with it: whoever adds it again has its login, the way back from a forgotten code. */
    @Synchronized fun forget() {
        code.forget()
        saved.edit { clear() }
        adult = emptySet(); cleared = emptySet(); found = emptyMap(); isOpen = false
        update()
    }
}
