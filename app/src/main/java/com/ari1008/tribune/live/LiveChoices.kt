// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import java.util.UUID
import kotlinx.serialization.Serializable

/** A list of channels the person made, such as "Sport". */
@Serializable
data class ChannelList(val id: String, val name: String, val channels: List<String> = emptyList())

/** The folders of the subscription worth reading: whole countries, then folder by folder. A phone has no use for 50,000 channels. */
@Serializable
data class FolderChoice(
    val isOn: Boolean = false,
    /** ISO codes. With none, every country is read. */
    val countries: Set<String> = emptySet(),
    /** Chosen one by one, whatever their country. */
    val added: Set<String> = emptySet(), val removed: Set<String> = emptySet(),
) {
    val readsAll: Boolean get() = !isOn || (countries.isEmpty() && removed.isEmpty())
    /** What it comes down to: two choices that read the same thing are one. */
    val effective: FolderChoice get() = if (readsAll) FolderChoice() else this

    /** A folder of no known country is read until the person says otherwise. */
    fun reads(folder: String): Boolean {
        if (readsAll || folder in added) return true
        if (folder in removed) return false
        if (countries.isEmpty()) return true
        return (ChannelName.countryOfFolder(folder) ?: return true) in countries
    }

    fun withCountry(code: String, isRead: Boolean): FolderChoice {
        // The country's own word is the last one.
        fun elsewhere(folder: String) = ChannelName.countryOfFolder(folder) != code
        return copy(countries = if (isRead) countries + code else countries - code, added = added.filterTo(HashSet(), ::elsewhere), removed = removed.filterTo(HashSet(), ::elsewhere))
    }

    fun withFolder(folder: String, isRead: Boolean): FolderChoice {
        val without = copy(added = added - folder, removed = removed - folder)
        if (without.copy(isOn = true).reads(folder) == isRead) return without
        return if (isRead) without.copy(added = without.added + folder) else without.copy(removed = without.removed + folder)
    }
}

/** A folder as the subscription gave it, left out or not: the choice is made among them. */
@Serializable
data class FolderTally(val name: String, val channels: Int, val adult: Int = 0) {
    companion object {
        fun of(channels: List<Channel>): List<FolderTally> {
            val counts = LinkedHashMap<String, IntArray>()
            for (c in channels) counts.getOrPut(c.group ?: continue) { IntArray(2) }.let { it[0]++; if (c.isAdult) it[1]++ }
            return counts.map { FolderTally(it.key, it.value[0], it.value[1]) }
        }
    }
}

/** Everything the person arranged in live TV. Of this device, and it goes with the subscription. */
@Serializable
data class LiveChoices(
    val lists: List<ChannelList> = emptyList(),
    /** Folders kept at the front, in this order. */
    val pins: List<String> = emptyList(),
    /** The names given to channels, by id. */
    val names: Map<String, String> = emptyMap(),
    val folders: FolderChoice = FolderChoice(),
    /** Another copy of the station takes over when a channel stops. */
    val switches: Boolean = true,
    val freeGuides: Boolean = true,
    /** Before the provider's own, for one that is wrong rather than incomplete. */
    val freeFirst: Boolean = false,
    /** The countries looked at lately, whose guides are worth reading. */
    val countries: List<String> = emptyList(),
) {
    /** Null when the name is blank. */
    fun withList(name: String, channel: String?): LiveChoices? {
        val clean = name.trim().ifEmpty { return null }
        return copy(lists = lists + ChannelList(UUID.randomUUID().toString(), clean, listOfNotNull(channel)))
    }
    fun renamedList(id: String, name: String) = if (name.isBlank()) this else changing(id) { it.copy(name = name.trim()) }
    fun withoutList(id: String) = copy(lists = lists.filterNot { it.id == id })
    fun toggled(channel: String, list: String) = changing(list) { it.copy(channels = if (channel in it.channels) it.channels - channel else it.channels + channel) }
    /** [shown] are the channels the page shows: those missing from the subscription for now keep their place. */
    fun moved(channel: String, list: String, by: Int, shown: List<String>) = changing(list) { l ->
        val other = shown.getOrNull(shown.indexOf(channel) + by)
        if (other == null || channel !in shown) l else l.copy(channels = l.channels.map { if (it == channel) other else if (it == other) channel else it })
    }
    fun renamed(channel: Channel, name: String): LiveChoices {
        val clean = name.trim()
        // Blank, or the provider's own: the first name is back.
        return copy(names = if (clean.isEmpty() || clean == channel.provided) names - channel.id else names + (channel.id to clean))
    }
    fun pinned(folder: String) = copy(pins = if (folder in pins) pins - folder else pins + folder)
    /** Past eight, the country looked at longest ago gives up its place. */
    fun looking(at: Set<String>) = copy(countries = (at.filter { it !in countries }.sorted() + countries).take(8))

    private fun changing(id: String, how: (ChannelList) -> ChannelList) = copy(lists = lists.map { if (it.id == id) how(it) else it })
}
