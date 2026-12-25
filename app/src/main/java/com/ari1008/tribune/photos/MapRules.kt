// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.photos

import com.ari1008.tribune.data.Photo
import kotlin.math.PI
import kotlin.math.asinh
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.pow
import kotlin.math.tan
import kotlinx.serialization.Serializable

/** A point of the map, which is a square from 0 to 1: west to east, north to south. */
data class MapPoint(val x: Double, val y: Double)

/** One square of a grid laid over the map. [cells] is how many fit across the world. */
@Serializable data class MapCell(val cells: Double, val x: Int, val y: Int) {
    operator fun contains(point: MapPoint) = floor(point.x * cells).toInt() == x && floor(point.y * cells).toInt() == y
}

/** The photos of one place, the latest first. It is put where that one was taken: the middle of two towns can be in the sea. */
class PhotoSpot(val cell: MapCell, val photos: List<Photo>, val at: MapPoint)

/** What the map shows: its middle, and how many times it was doubled in size. */
data class MapView(val center: MapPoint, val zoom: Double) {
    /** [size] is the world's, in pixels, before any zoom. The point under [px], [py] from the middle stays where it is. */
    fun zoomed(by: Double, size: Double, px: Double = 0.0, py: Double = 0.0): MapView {
        val new = by.coerceIn(MIN_ZOOM - zoom, MAX_ZOOM - zoom)
        val before = size * 2.0.pow(zoom); val after = size * 2.0.pow(zoom + new)
        return MapView(MapPoint(center.x + px / before - px / after, center.y + py / before - py / after), zoom + new).inside()
    }
    fun moved(px: Double, py: Double, size: Double): MapView = (size * 2.0.pow(zoom)).let { copy(center = MapPoint(center.x + px / it, center.y + py / it)).inside() }
    private fun inside() = copy(center = MapPoint(center.x.coerceIn(0.0, 1.0), center.y.coerceIn(0.0, 1.0)))

    companion object {
        const val MIN_ZOOM = 1.0
        const val MAX_ZOOM = 18.0
    }
}

object MapRules {
    fun point(latitude: Double, longitude: Double): MapPoint {
        // The map stops short of the poles.
        val angle = latitude.coerceIn(-85.05, 85.05) * PI / 180
        return MapPoint((longitude + 180) / 360, (1 - asinh(tan(angle)) / PI) / 2)
    }

    /** Null without a place. A camera that found none sometimes writes zeros, in the middle of the sea. */
    fun point(photo: Photo): MapPoint? {
        val latitude = photo.details.latitude ?: return null
        val longitude = photo.details.longitude ?: return null
        return if (latitude == 0.0 && longitude == 0.0 || latitude !in -90.0..90.0 || longitude !in -180.0..180.0) null else point(latitude, longitude)
    }

    /** Photos too close to be told apart are shown as one. [cells] only changes with whole zooms, or the groups would dance under the finger. */
    fun spots(photos: List<Photo>, cells: Double): List<PhotoSpot> = photos.mapNotNull { photo -> point(photo)?.let { photo to it } }
        .groupBy { (_, at) -> MapCell(cells, floor(at.x * cells).toInt(), floor(at.y * cells).toInt()) }
        .map { (cell, all) -> all.sortedByDescending { it.first.day }.let { latest -> PhotoSpot(cell, latest.map { it.first }, latest.first().second) } }

    /** Everything at once, as close as it can be. [size] is the world's in pixels before any zoom. */
    fun around(points: List<MapPoint>, width: Double, height: Double, size: Double): MapView {
        if (points.isEmpty()) return MapView(MapPoint(0.5, 0.35), MapView.MIN_ZOOM)
        val left = points.minOf { it.x }; val right = points.maxOf { it.x }
        val top = points.minOf { it.y }; val bottom = points.maxOf { it.y }
        fun fit(room: Double, part: Double) = if (part <= 0) MapView.MAX_ZOOM else ln(room * 0.7 / (size * part)) / ln(2.0)
        // A single place is shown with the town around it.
        return MapView(MapPoint((left + right) / 2, (top + bottom) / 2), minOf(fit(width, right - left), fit(height, bottom - top)).coerceIn(MapView.MIN_ZOOM, 14.0))
    }
}
