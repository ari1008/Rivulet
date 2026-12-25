// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import java.io.ByteArrayOutputStream

/**
 * Cuts a live MPEG-TS stream into HLS segments. An IPTV channel is one endless stream, which a Cast device can't open;
 * the same bytes in short files with a playlist, it can.
 */
class TsSegmenter(
    /** Long enough for few requests, short enough to start quickly. A cut waits for the next key frame. */
    private val target: Double = 4.0,
    /** A stream that marks no key frame is still cut, so that something plays. */
    private val longest: Double = 12.0,
) {
    class Segment(
        val number: Int, val seconds: Double, val data: ByteArray,
        /** The stream was joined again before this segment, so its clock jumps. */
        val isBreak: Boolean,
    )

    private var pending = ByteArray(0)
    private var current = ByteArrayOutputStream()
    private var associations = ByteArray(0)
    private var map = ByteArray(0)
    private var mapPid = -1
    private var videoPid = -1
    private var start: Double? = null
    private var last: Double? = null
    private var number = 0
    private var isBreak = false
    /** The video's stream type in the programme map: 0x1B is H.264. */
    private var videoType: Int? = null

    /** H.264 is the only video a Cast device reads from this container. */
    val isUnsupported get() = videoType != null && videoType != 0x1B

    /** The segments [bytes] complete. */
    fun append(bytes: ByteArray, length: Int = bytes.size): List<Segment> {
        val all = pending.copyOf(pending.size + length)
        bytes.copyInto(all, pending.size, 0, length)
        val done = ArrayList<Segment>()
        var at = 0
        while (all.size - at >= PACKET) {
            if (all[at] != SYNC) { at++; continue }
            take(all, at)?.let(done::add)
            at += PACKET
        }
        pending = all.copyOfRange(at, all.size)
        return done
    }

    /** The source was opened again: what follows starts a new segment on a new clock. */
    fun restart() {
        pending = ByteArray(0); current.reset(); start = null; last = null
        isBreak = number > 0
    }

    private fun take(b: ByteArray, at: Int): Segment? {
        fun byte(i: Int) = b[at + i].toInt() and 0xFF
        val pid = (byte(1) and 0x1F shl 8) or byte(2)
        val startsUnit = byte(1) and 0x40 != 0
        val adapts = byte(3) and 0x20 != 0
        val from = at + 4 + if (adapts) byte(4) + 1 else 0
        val end = at + PACKET
        val hasPayload = byte(3) and 0x10 != 0 && from < end

        if (startsUnit && hasPayload) {
            if (pid == 0) {
                mapPid = mapPid(b, from, end) ?: mapPid
                associations = b.copyOfRange(at, end)
            } else if (pid == mapPid) {
                readMap(b, from, end)
                map = b.copyOfRange(at, end)
            }
        }
        var finished: Segment? = null
        if (pid == videoPid && startsUnit && hasPayload) time(b, from, end)?.let { time ->
            finished = cut(time, adapts && byte(4) > 0 && byte(5) and 0x40 != 0 || startsKeyFrame(b, from, end))
        }
        // Bytes before the first key frame could not be shown.
        if (start != null) current.write(b, at, PACKET)
        return finished
    }

    private fun cut(time: Double, isKey: Boolean): Segment? {
        val began = start ?: run { if (isKey) open(time); return null }
        val length = time - began
        // The clock went back or jumped: close what there is at its last sane length.
        if (length < 0 || length >= longest * 3) {
            val segment = close(((last ?: began) - began).coerceAtLeast(0.1))
            isBreak = true
            open(time)
            return segment
        }
        last = time
        // Frame times are rounded, so a key frame due at the target may read a hair early.
        if (!(isKey && length >= target - 0.05 || length >= longest)) return null
        return close(length).also { open(time) }
    }

    private fun open(time: Double) {
        start = time; last = time
        current.reset()
        // Each segment has to open with the tables that say what is in it.
        current.write(associations); current.write(map)
    }

    private fun close(seconds: Double) = Segment(number++, seconds, current.toByteArray(), isBreak).also { isBreak = false }

    // Tables. A section comes after a pointer, and ends with a checksum left out here.

    private fun section(b: ByteArray, from: Int, end: Int): IntRange? {
        val first = from + 1 + (b[from].toInt() and 0xFF)
        if (first + 3 >= end) return null
        val length = 3 + ((b[first + 1].toInt() and 0x0F shl 8) or (b[first + 2].toInt() and 0xFF))
        return first until minOf(first + length - 4, end)
    }

    private fun mapPid(b: ByteArray, from: Int, end: Int): Int? {
        val table = section(b, from, end) ?: return null
        if (b[table.first].toInt() != 0) return null
        for (i in table.first + 8..table.last - 3 step 4) {
            // Programme 0 is the network's own table.
            if (b[i].toInt() != 0 || b[i + 1].toInt() != 0) return (b[i + 2].toInt() and 0x1F shl 8) or (b[i + 3].toInt() and 0xFF)
        }
        return null
    }

    private fun readMap(b: ByteArray, from: Int, end: Int) {
        val table = section(b, from, end) ?: return
        val t = table.first
        if (b[t].toInt() != 2 || table.last - t < 12) return
        var i = t + 12 + ((b[t + 10].toInt() and 0x0F shl 8) or (b[t + 11].toInt() and 0xFF))
        while (i + 4 <= table.last) {
            val type = b[i].toInt() and 0xFF
            if (type in VIDEO_TYPES) {
                videoType = type
                videoPid = (b[i + 1].toInt() and 0x1F shl 8) or (b[i + 2].toInt() and 0xFF)
                return
            }
            i += 5 + ((b[i + 3].toInt() and 0x0F shl 8) or (b[i + 4].toInt() and 0xFF))
        }
    }

    // Frames

    /** The time a frame is shown at, in seconds, from the header in front of it. */
    private fun time(b: ByteArray, from: Int, end: Int): Double? {
        if (end - from < 14 || b[from].toInt() != 0 || b[from + 1].toInt() != 0 || b[from + 2].toInt() != 1 || b[from + 7].toInt() and 0x80 == 0) return null
        fun part(i: Int) = b[from + i].toLong() and 0xFF
        val ticks = (part(9) and 0x0E shl 29) or (part(10) shl 22) or (part(11) and 0xFE shl 14) or (part(12) shl 7) or (part(13) shr 1)
        return ticks / 90_000.0
    }

    /** Many IPTV sources never set the key-frame flag. The parameters an H.264 key frame needs come right before it. */
    private fun startsKeyFrame(b: ByteArray, from: Int, end: Int): Boolean {
        if (end - from <= 9) return false
        for (i in from + 9 + (b[from + 8].toInt() and 0xFF) until end - 3) {
            if (b[i].toInt() == 0 && b[i + 1].toInt() == 0 && b[i + 2].toInt() == 1) {
                val type = b[i + 3].toInt() and 0x1F
                if (type == 7 || type == 5) return true
            }
        }
        return false
    }

    companion object {
        const val PACKET = 188
        private const val SYNC: Byte = 0x47
        private val VIDEO_TYPES = setOf(0x01, 0x02, 0x10, 0x1B, 0x24)
    }
}
