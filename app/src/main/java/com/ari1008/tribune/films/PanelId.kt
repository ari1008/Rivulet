// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.films

/** The ids of a subscription's titles. An episode names its series: a panel only finds one through the other. */
sealed interface PanelId {
    data class Film(val id: String) : PanelId
    data class Series(val id: String) : PanelId
    data class Season(val series: String, val number: Int) : PanelId
    data class Episode(val series: String, val id: String) : PanelId

    val text: String get() = when (this) {
        is Film -> FILM + id
        is Series -> SERIES + id
        is Season -> "$SEASON$number:$series"
        is Episode -> "$EPISODE$id:$series"
    }

    companion object {
        const val SOURCE = "iptv:"
        const val FILM = "iptv:m:"
        const val SERIES = "iptv:s:"
        private const val SEASON = "iptv:n:"
        private const val EPISODE = "iptv:e:"

        fun of(text: String): PanelId? = when {
            text.startsWith(FILM) -> Film(text.removePrefix(FILM))
            text.startsWith(SERIES) -> Series(text.removePrefix(SERIES))
            text.startsWith(SEASON) -> text.removePrefix(SEASON).split(':', limit = 2).takeIf { it.size == 2 }?.let { (number, series) -> number.toIntOrNull()?.let { Season(series, it) } }
            text.startsWith(EPISODE) -> text.removePrefix(EPISODE).split(':', limit = 2).takeIf { it.size == 2 }?.let { (id, series) -> Episode(series, id) }
            else -> null
        }
    }
}
