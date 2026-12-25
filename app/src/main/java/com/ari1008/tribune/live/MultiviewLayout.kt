// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

/** Where up to four 16:9 pictures go in any window, wide or tall, as large as they fit. */
object MultiviewLayout {
    data class Frame(val x: Float, val y: Float, val width: Float, val height: Float)
    private const val ASPECT = 16f / 9f
    /** The part of the window the big picture takes, along its long side. */
    private const val MAIN = 0.72f

    /** One frame for each picture. [main] makes that one big, with the others in a strip beside or under it. */
    fun frames(count: Int, main: Int?, width: Float, height: Float, gap: Float): List<Frame> {
        if (count <= 0 || width <= 0 || height <= 0) return emptyList()
        val area = Frame(0f, 0f, width, height)
        if (main == null || count < 2 || main !in 0 until count) return grid(count, area, gap)
        val big: Frame; val strip: Frame
        if (width >= height) {
            val w = (width - gap) * MAIN
            big = Frame(0f, 0f, w, height); strip = Frame(w + gap, 0f, width - w - gap, height)
        } else {
            val h = minOf((height - gap) * MAIN, width / ASPECT)
            big = Frame(0f, 0f, width, h); strip = Frame(0f, h + gap, width, height - h - gap)
        }
        return grid(count - 1, strip, gap).toMutableList().apply { add(main, grid(1, big, gap)[0]) }
    }

    /** The number of columns that gives the largest pictures. A short last row is centered. */
    private fun grid(count: Int, area: Frame, gap: Float): List<Frame> {
        fun rows(columns: Int) = (count + columns - 1) / columns
        fun cell(columns: Int): Float = minOf((area.width - (columns - 1) * gap) / columns, (area.height - (rows(columns) - 1) * gap) / rows(columns) * ASPECT).coerceAtLeast(0f)
        val columns = (1..count).maxBy(::cell)
        val w = cell(columns); val h = w / ASPECT
        val all = rows(columns) * h + (rows(columns) - 1) * gap
        return (0 until count).map { i ->
            val row = i / columns
            val inRow = minOf(columns, count - row * columns)
            val line = inRow * w + (inRow - 1) * gap
            Frame(area.x + (area.width - line) / 2 + (i % columns) * (w + gap), area.y + (area.height - all) / 2 + row * (h + gap), w, h)
        }
    }
}
