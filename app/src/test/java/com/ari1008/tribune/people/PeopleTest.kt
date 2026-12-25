// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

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
}
