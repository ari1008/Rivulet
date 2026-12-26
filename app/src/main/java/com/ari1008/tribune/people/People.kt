// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

import android.content.SharedPreferences
import androidx.core.content.edit
import com.ari1008.tribune.locks.LockCode
import com.ari1008.tribune.services.ServiceJson
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.Transient
import kotlinx.serialization.encodeToString

/** One of the people sharing the app. */
@Serializable
data class Viewer(
    val id: String, val name: String,
    /** Set for a child: the titles they see are rated for this age, or below. */
    val childAge: Int? = null,
    /** Whether they watch the home's live TV and IPTV films. Null for those added before there was a choice, who do. */
    val watchesLive: Boolean? = null,
) {
    val isFirst get() = id == FIRST
    val isChild get() = !isFirst && childAge != null
    val seesLive get() = isFirst || watchesLive != false
    /** What follows their keys. The first person has the plain ones, so nothing moves when a second one is added. */
    val suffix get() = if (isFirst) null else id

    companion object {
        const val FIRST = "first"
        fun key(base: String, viewer: String?) = if (viewer == null) base else "${base}_viewer_$viewer"
    }
}

/**
 * The people at home. Each has their own teams, favorite channels, lists, hidden scores, accounts, and what they watched
 * of the subscription's films. What was watched on a server belongs to the server's own user, and each can have theirs.
 *
 * The first person sets up the servers, the subscription and the other people; the others only watch.
 */
@Serializable
data class People(
    /** Empty until a second person is added; then the first person leads. */ val viewers: List<Viewer> = emptyList(), val activeId: String = Viewer.FIRST,
    /** Those who have a code. The codes themselves are in the vault. */ @Transient val coded: Set<String> = emptySet(),
) {
    val active get() = viewers.firstOrNull { it.id == activeId }
    val suffix get() = active?.suffix
    val isShared get() = viewers.size > 1
    /** Whether the person here sets up the servers, the subscription and the other people. */
    val isManager get() = suffix == null
    /** The age of the child here, null when it is an adult. */
    val childAge get() = active?.takeIf { it.isChild }?.childAge
    val hasChildren get() = viewers.any { it.isChild }
    /** A child could walk out of their profile. */
    val isOpenToChildren get() = hasChildren && Viewer.FIRST !in coded

    /** Null when the name is blank. The person already here becomes the first one, with all they had. */
    fun adding(name: String, me: String, id: String): People? {
        val clean = cleaned(name) ?: return null
        // Live TV is given person by person: a subscription often plays on one screen at a time.
        return copy(viewers = viewers.ifEmpty { listOf(Viewer(Viewer.FIRST, me)) } + Viewer(id, clean, watchesLive = false))
    }
    fun renaming(id: String, name: String): People { val clean = cleaned(name) ?: return this; return changing(id) { it.copy(name = clean) } }
    /** The first person stays. */
    fun without(id: String) = if (id == Viewer.FIRST) this else copy(viewers = viewers.filter { it.id != id }, activeId = if (activeId == id) Viewer.FIRST else activeId, coded = coded - id)
    fun using(id: String) = if (viewers.any { it.id == id }) copy(activeId = id) else this
    /** Null makes them an adult again. The first person needs a code before: it is what keeps a child in their profile. */
    fun aged(id: String, age: Int?) = if (!isManager || id == Viewer.FIRST || age != null && Viewer.FIRST !in coded) this else changing(id) { it.copy(childAge = age) }
    fun watchingLive(id: String, watches: Boolean) = if (!isManager || id == Viewer.FIRST) this else changing(id) { it.copy(watchesLive = watches) }

    /** Whether the children's profiles would open on everyone else's without this code. */
    fun needsCode(id: String) = id == Viewer.FIRST && hasChildren

    /**
     * Whose code has to be typed to enter a profile. With a child at home, one that has no code of its own takes the first
     * person's, unless it is a child's no older than the one here.
     */
    fun codeHolder(id: String): String? {
        if (id in coded) return id
        if (!hasChildren || Viewer.FIRST !in coded) return null
        val age = viewers.firstOrNull { it.id == id }?.takeIf { it.isChild }?.childAge
        return if (age != null && age <= (childAge ?: Int.MAX_VALUE)) null else Viewer.FIRST
    }

    private fun changing(id: String, how: (Viewer) -> Viewer) = copy(viewers = viewers.map { if (it.id == id) how(it) else it })
    private fun cleaned(name: String) = name.trim().take(30).ifEmpty { null }
}

class PeopleStore(
    private val saved: SharedPreferences,
    /** Where each person's code is kept. */ private val codes: (id: String) -> LockCode,
    /** Makes every store read the new person's settings. */ private val switched: () -> Unit, private val forget: (String) -> Unit,
) {
    private val locks = HashMap<String, LockCode>()
    private fun lock(id: String) = locks.getOrPut(id) { codes(id) }
    private val _state = MutableStateFlow((saved.getString(KEY, null)?.let { runCatching { ServiceJson.decodeFromString<People>(it) }.getOrNull() } ?: People()).let(::withCodes))
    val state = _state.asStateFlow()
    private fun withCodes(people: People) = people.copy(coded = people.viewers.mapNotNullTo(HashSet()) { v -> v.id.takeIf { lock(it).isChosen } })

    private fun keep(people: People) {
        val before = _state.value
        if (people == before) return
        saved.edit { putString(KEY, ServiceJson.encodeToString(people)) }
        _state.value = people
        if (people.suffix != before.suffix) switched()
    }

    /** Adds a person, who takes the app once someone hands it to them. Their id, or null when the name is blank. */
    fun add(name: String, me: String): String? {
        val id = UUID.randomUUID().toString().take(8)
        keep(_state.value.adding(name, me, id) ?: return null)
        return id
    }
    fun rename(id: String, name: String) = keep(_state.value.renaming(id, name))
    fun setChildAge(id: String, age: Int?) = keep(_state.value.aged(id, age))
    fun setWatchesLive(id: String, watches: Boolean) = keep(_state.value.watchingLive(id, watches))
    /** Removes a person and all they had. */
    fun delete(id: String) {
        if (id == Viewer.FIRST) return
        lock(id).forget(); locks.remove(id)
        keep(_state.value.without(id)); forget(id)
    }

    /** Null takes the code away, unless a child's profile relies on it. */
    fun setCode(id: String, code: String?): Boolean {
        val people = _state.value
        if (people.viewers.none { it.id == id }) return false
        if (code == null) { if (people.needsCode(id)) return false; lock(id).forget() }
        else if (code.length != CODE_LENGTH || !lock(id).choose(code)) return false
        _state.value = withCodes(people)
        return true
    }

    /** The first person proved who they are another way: their code is no longer asked for, and one has to be chosen again. */
    fun forgetFirstCode() { lock(Viewer.FIRST).forget(); locks.remove(Viewer.FIRST); _state.value = withCodes(_state.value) }

    /** The only way into a profile: checks the code when there is one, then gives the app to the person. */
    fun enter(id: String, code: String? = null, now: Long = System.currentTimeMillis()): LockCode.Attempt {
        val people = _state.value
        people.codeHolder(id)?.let { holder -> val attempt = lock(holder).attempt(code.orEmpty(), now); if (attempt != LockCode.Attempt.Opened) return attempt }
        keep(people.using(id))
        _question.value = Question.NONE
        return LockCode.Attempt.Opened
    }

    // Who is watching?

    enum class Question { NONE, /** Someone wants to change, and may change their mind. */ OFFERED, /** Nothing shows before the answer. */ ASKED }

    /** After how long away the app asks who is there; null never asks. A choice of this device alone. */
    private val _askAfter = MutableStateFlow(saved.getLong(ASK_AFTER, ASK_DEFAULT_MS).takeIf { it >= 0 })
    val askAfter = _askAfter.asStateFlow()
    fun askAfter(time: Long?) { saved.edit { putLong(ASK_AFTER, time ?: -1) }; _askAfter.value = time }

    private val _question = MutableStateFlow(if (_state.value.isShared && _askAfter.value != null) Question.ASKED else Question.NONE)
    val question = _question.asStateFlow()
    fun offer() { if (_question.value == Question.NONE && _state.value.isShared) _question.value = Question.OFFERED }
    fun cancel() { if (_question.value == Question.OFFERED) _question.value = Question.NONE }

    private var leftAt: Long? = null
    fun left(now: Long) { leftAt = now }
    /** [isBusy]: something still plays, on a TV or as music, for whoever started it. */
    fun came(now: Long, isBusy: Boolean) {
        val left = leftAt ?: return
        leftAt = null
        val after = _askAfter.value ?: return
        if (_state.value.isShared && !isBusy && now - left >= after) _question.value = Question.ASKED
    }

    companion object {
        const val KEY = "people"
        const val CODE_LENGTH = 4
        private const val ASK_AFTER = "askAfter"
        const val ASK_DEFAULT_MS = 300_000L
        val ASK_CHOICES = listOf(null, 0L, 30_000L, 300_000L, 600_000L, 1_800_000L)
    }
}
