// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.transfer

import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.services.ServiceJson
import com.ari1008.tribune.tracking.Opinion
import com.ari1008.tribune.tracking.Tracked
import com.ari1008.tribune.tracking.TrackingEvent
import com.ari1008.tribune.tracking.TrackingHub
import com.ari1008.tribune.tracking.TrackingService
import java.io.IOException
import java.io.InputStream
import java.io.PipedInputStream
import java.io.PipedOutputStream
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ExecutionException
import kotlinx.serialization.encodeToString
import org.junit.Assert.*
import org.junit.Test

class TransferTest {
    /** Both ends, over two pipes. [spoil] changes one byte of what the receiver says. */
    private fun pair(spoil: Int? = null): Pair<SealedLink, SealedLink> {
        val toReceiver = PipedOutputStream(); val toSender = PipedOutputStream()
        val atReceiver = PipedInputStream(toReceiver, 1 shl 16); val atSender = PipedInputStream(toSender, 1 shl 16)
        val spoiled = object : InputStream() {
            var at = 0
            override fun read(): Int { val byte = atSender.read(); return if (at++ == spoil) byte xor 1 else byte }
            override fun read(b: ByteArray, off: Int, len: Int): Int { val byte = read(); if (byte < 0) return -1; b[off] = byte.toByte(); return 1 }
        }
        val receiver = CompletableFuture.supplyAsync { SealedLink.receiver(atReceiver, toSender, "TV") }
        val sender = try { SealedLink.sender(spoiled, toReceiver, "Phone") } finally { if (spoil != null) { toReceiver.close(); toSender.close() } }
        return try { sender to receiver.get() } catch (e: ExecutionException) { throw e.cause!! }
    }

    @Test fun `both screens show the same digits and what is said comes through`() {
        val (sender, receiver) = pair()
        assertEquals(sender.code, receiver.code)
        assertTrue(sender.code.matches(Regex("\\d{6}")))
        assertEquals(listOf("TV", "Phone"), listOf(sender.name, receiver.name))
        repeat(2) { sender.send("été $it".toByteArray()); assertEquals("été $it", receiver.receive().decodeToString()) }
        receiver.send("ok".toByteArray())
        assertEquals("ok", sender.receive().decodeToString())
    }
    @Test fun `two transfers never share their digits`() { assertTrue((1..4).map { pair().first.code }.toSet().size > 1) }
    @Test fun `a key other than the one promised is refused`() {
        // The hello, the name and the promise are 22 + 6 + 36 bytes; the key follows.
        assertThrows(IOException::class.java) { pair(spoil = 22 + 6 + 36 + 4 + 60) }
    }

    @Test fun `only what the person chose leaves the device`() {
        for ((file, key) in listOf("sport" to "follows_viewer_a1b2c3d4", "live" to "choices", "live" to "favorites", "people" to "people", "adult" to "cleared", "films" to "on")) assertTrue("$file $key", Belongings.mayLeave(file, key))
        for ((file, key) in listOf("sport" to "log", "live" to "listRead", "live" to "folders", "films" to "source", "device" to "id", "vault" to "emby")) assertFalse("$file $key", Belongings.mayLeave(file, key))
        assertTrue(Belongings.isSignIn("emby"))
        assertFalse(Belongings.isSignIn("tracking.TRAKT_viewer_a1b2c3d4"))
    }
    @Test fun `stars come along and the accounts stay`() {
        val film = Tracked(true, "Heat", 1995, Ids(tmdb = 949))
        val state = TrackingHub.State(mapOf(TrackingService.TRAKT to "id"), mapOf(film.key to Opinion(8)), listOf(TrackingHub.Pending(TrackingService.TRAKT, TrackingEvent.Rated(8), film)), asks = true)
        val left = ServiceJson.decodeFromString<TrackingHub.State>(Belongings.withoutAccounts(ServiceJson.encodeToString(state))!!)
        assertEquals(TrackingHub.State(opinions = state.opinions, asks = true), left)
        assertNull(Belongings.withoutAccounts("nonsense"))
    }
    @Test fun `the address on the other screen is read`() {
        assertEquals(NearDevice("192.168.1.20:41234", "192.168.1.20", 41234), Transfer.typed(" 192.168.1.20:41234 "))
        for (wrong in listOf("", "192.168.1.20", ":80", "a:99999")) assertNull(wrong, Transfer.typed(wrong))
    }
}
