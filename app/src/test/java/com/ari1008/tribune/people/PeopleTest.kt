// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

import android.content.SharedPreferences
import com.ari1008.tribune.locks.LockCode
import com.ari1008.tribune.ui.Page
import org.junit.Assert.*
import org.junit.Test

class PeopleTest {
    private val two = People().adding(" Léa ", "Me", "a1b2c3d4")!!

    @Test fun `the first person keeps the plain keys`() {
        assertEquals(listOf("Me", "Léa"), two.viewers.map { it.name })
        assertNull(two.suffix)
        assertEquals("follows", Viewer.key("follows", two.suffix))
        assertEquals("follows_viewer_a1b2c3d4", Viewer.key("follows", two.using("a1b2c3d4").suffix))
        assertEquals("tracking.TRAKT", Viewer.key("tracking.TRAKT", null))
    }
    @Test fun `a person deleted gives the app back to the first who stays`() {
        val left = two.using("a1b2c3d4").without("a1b2c3d4")
        assertEquals(Viewer.FIRST, left.activeId)
        assertEquals(left, left.without(Viewer.FIRST))
        assertFalse(left.isShared)
    }
    @Test fun `blank names and strangers are refused`() {
        assertNull(People().adding("  ", "Me", "x"))
        assertEquals(two, two.renaming("a1b2c3d4", " "))
        assertEquals(two, two.using("nobody"))
    }

    private val lea = "a1b2c3d4"
    private val home = two.copy(coded = setOf(Viewer.FIRST)).aged(lea, 10)

    @Test fun `someone new has no live TV, and those from before keep it`() {
        assertFalse(two.viewers[1].seesLive)
        assertTrue(two.watchingLive(lea, true).viewers[1].seesLive)
        assertTrue(Viewer("old", "Old").seesLive)
        assertTrue(two.viewers[0].seesLive)
    }
    @Test fun `a child needs the first person's code to exist`() {
        assertEquals(two, two.aged(lea, 10))
        assertEquals(10, home.using(lea).childAge)
        assertTrue(home.needsCode(Viewer.FIRST))
        assertFalse(home.isOpenToChildren)
        assertTrue(home.copy(coded = emptySet()).isOpenToChildren)
        assertNull(home.aged(lea, null).using(lea).childAge)
    }
    @Test fun `only the first person changes what others may see`() {
        val asChild = home.using(lea)
        assertEquals(asChild, asChild.aged(lea, null))
        assertEquals(asChild, asChild.watchingLive(lea, true))
        assertEquals(home, home.aged(Viewer.FIRST, 6))
    }
    @Test fun `a child leaves with a code, and goes to a younger one without`() {
        val all = home.adding("Tom", "Me", "tom")!!.aged("tom", 6).adding("Max", "Me", "max")!!
        val asLea = all.using(lea)
        assertEquals(Viewer.FIRST, asLea.codeHolder(Viewer.FIRST))
        assertEquals("a member without a code", Viewer.FIRST, asLea.codeHolder("max"))
        assertNull(asLea.codeHolder("tom"))
        assertEquals("an older child", Viewer.FIRST, all.using("tom").codeHolder(lea))
        assertEquals("their own", "max", all.copy(coded = all.coded + "max").codeHolder("max"))
        assertNull("no child at home", two.codeHolder(lea))
    }

    // The store

    private val kept = HashMap<String, String?>()
    private val saved = Settings()
    private var switches = 0
    private fun store() = PeopleStore(saved, { id -> LockCode({ kept[id] }, { kept[id] = it }) }, { switches++ }, { kept.remove("things$it") })

    @Test fun `only the right code opens a profile`() {
        val store = store()
        val id = store.add("Léa", "Me")!!
        assertEquals("a new person does not take the app", Viewer.FIRST, store.state.value.activeId)
        assertFalse(store.setCode(id, "12345"))
        assertTrue(store.setCode(id, "1234"))
        assertEquals(LockCode.Attempt.Wrong, store.enter(id))
        assertEquals(LockCode.Attempt.Wrong, store.enter(id, "1235"))
        assertEquals(0, switches)
        assertEquals(LockCode.Attempt.Opened, store.enter(id, "1234"))
        assertEquals(id, store.state.value.activeId); assertEquals(1, switches)
    }
    @Test fun `the code that keeps children in stays`() {
        val store = store()
        val id = store.add("Tom", "Me")!!
        store.setChildAge(id, 8); assertFalse(store.state.value.hasChildren)
        store.setCode(Viewer.FIRST, "0000"); store.setChildAge(id, 8)
        assertFalse(store.setCode(Viewer.FIRST, null))
        assertEquals(LockCode.Attempt.Opened, store.enter(id))
        assertEquals(LockCode.Attempt.Wrong, store.enter(Viewer.FIRST, ""))
        store.forgetFirstCode()
        assertTrue(store.state.value.isOpenToChildren)
        assertEquals(LockCode.Attempt.Opened, store.enter(Viewer.FIRST))
    }
    @Test fun `it asks who is there once away for long enough`() {
        val store = store()
        store.left(0); store.came(9_000_000, false)
        assertEquals("alone", PeopleStore.Question.NONE, store.question.value)
        store.add("Léa", "Me")
        store.left(0); store.came(PeopleStore.ASK_DEFAULT_MS - 1, false)
        assertEquals(PeopleStore.Question.NONE, store.question.value)
        store.left(0); store.came(PeopleStore.ASK_DEFAULT_MS, isBusy = true)
        assertEquals(PeopleStore.Question.NONE, store.question.value)
        store.left(0); store.came(PeopleStore.ASK_DEFAULT_MS, false)
        assertEquals(PeopleStore.Question.ASKED, store.question.value)
        store.cancel(); assertEquals(PeopleStore.Question.ASKED, store.question.value)
        store.enter(Viewer.FIRST); assertEquals(PeopleStore.Question.NONE, store.question.value)
        store.offer(); store.cancel(); assertEquals(PeopleStore.Question.NONE, store.question.value)
        assertEquals("the app was closed", PeopleStore.Question.ASKED, store().question.value)
        store.askAfter(null); assertEquals(PeopleStore.Question.NONE, store().question.value)
    }

    // What each may open

    @Test fun `each role opens its own pages`() {
        val first = Access(home, hasLive = true, ownsLive = true)
        val child = Access(home.using(lea), hasLive = true, ownsLive = false)
        val member = Access(two.using(lea), hasLive = false, ownsLive = false)
        val withTheirs = Access(two.using(lea), hasLive = true, ownsLive = true)
        val panel = Page.Detail("iptv:movie:1")
        for (page in listOf(Page.People, Page.LiveSettings, Page.Services, Page.Tracking, Page.Adults, panel, Page.Live)) assertTrue("$page", first.allows(page))
        assertFalse(first.allows(Page.OwnLive))
        for (page in listOf(Page.People, Page.PersonSettings(lea), Page.LiveSettings, Page.Tracking, Page.SeerrAccount, Page.Adults, Page.AddServer, Page.OwnLive, panel)) assertFalse("$page", child.allows(page))
        for (page in listOf(Page.Home, Page.Live, Page.Downloads, Page.Detail("12"))) assertTrue("$page", child.allows(page))
        for (page in listOf(Page.Live, Page.Recordings, Page.Watch("1", ""), panel, Page.People, Page.PersonSettings(Viewer.FIRST), Page.Adults)) assertFalse("$page", member.allows(page))
        for (page in listOf(Page.OwnLive, Page.PersonSettings(lea), Page.SeerrAccount, Page.Tracking)) assertTrue("$page", member.allows(page))
        for (page in listOf(Page.LiveSettings, Page.Live, panel, Page.Adults)) assertTrue("$page", withTheirs.allows(page))
        assertFalse(withTheirs.allows(Page.Recorder))
    }

    @Test fun `ratings of several countries`() {
        val ages = mapOf("G" to 0, "PG" to 8, "PG-13" to 13, "TV-Y7" to 7, "TV-MA" to 17, "FR-12" to 12, "fr/Tous publics" to 0, "de/16" to 16, "GB-PG" to 8, "FSK 12" to 12, "12A" to 12, "-10" to 10, "18+" to 18, "R" to 17)
        for ((text, age) in ages) assertEquals(text, age, AgeRating.of(text))
        for (text in listOf(null, "", "NR", "Unrated", "Not Rated", "ages 3 and older they say")) assertNull("$text", AgeRating.of(text))
        assertTrue(AgeRating.suits("FR-10", 10)); assertFalse(AgeRating.suits("FR-12", 10)); assertFalse(AgeRating.suits(null, 16))
    }
}

/** Settings kept in memory. */
private class Settings : SharedPreferences {
    private val all = HashMap<String, Any?>()
    override fun getAll() = all
    override fun getString(key: String, or: String?) = all[key] as String? ?: or
    override fun getStringSet(key: String, or: Set<String>?): Set<String>? = or
    override fun getInt(key: String, or: Int) = all[key] as Int? ?: or
    override fun getLong(key: String, or: Long) = all[key] as Long? ?: or
    override fun getFloat(key: String, or: Float) = or
    override fun getBoolean(key: String, or: Boolean) = all[key] as Boolean? ?: or
    override fun contains(key: String) = key in all
    override fun registerOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
    override fun unregisterOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
    override fun edit() = object : SharedPreferences.Editor {
        private fun put(key: String, value: Any?) = apply { all[key] = value }
        override fun putString(key: String, value: String?) = put(key, value)
        override fun putStringSet(key: String, value: Set<String>?) = put(key, value)
        override fun putInt(key: String, value: Int) = put(key, value)
        override fun putLong(key: String, value: Long) = put(key, value)
        override fun putFloat(key: String, value: Float) = put(key, value)
        override fun putBoolean(key: String, value: Boolean) = put(key, value)
        override fun remove(key: String) = apply { all.remove(key) }
        override fun clear() = apply { all.clear() }
        override fun commit() = true
        override fun apply() {}
    }
}
