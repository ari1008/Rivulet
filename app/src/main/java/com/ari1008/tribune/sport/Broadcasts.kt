// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.sport

import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.ChannelName
import com.ari1008.tribune.live.CountryLineup
import com.ari1008.tribune.live.CountryOrder
import com.ari1008.tribune.live.Programme
import com.ari1008.tribune.live.ReplayId
import java.time.Instant
import java.time.ZoneId
import kotlin.math.abs

/** What a channel speaks, as far as it matters here: French first, then English. */
enum class BroadcastLanguage(val label: String?) {
    FRENCH("FR"), ENGLISH("EN"), OTHER(null);

    companion object {
        /** By the country a channel is filed under. Null when nothing tells. */
        fun of(country: String?): BroadcastLanguage? = when (country) {
            null -> null
            "fr", "be", "ch" -> FRENCH
            "gb", "us", "ie", "au", "ca" -> ENGLISH
            else -> OTHER
        }

        /** By the language a programme is described in. Null when too little is said. */
        fun spoken(about: String?): BroadcastLanguage? {
            val words = TeamNames.folded(about?.takeIf { it.length > 20 } ?: return null).split(' ')
            val scores = SMALL_WORDS.map { (language, small) -> language to words.count { it in small } }
            val best = scores.maxBy { it.second }
            // Neighbours share words: a tie says nothing.
            return best.first.takeIf { best.second >= 2 && scores.count { it.second == best.second } == 1 }
        }

        // Only words the other languages do not have, "de" and "a" being in nearly all.
        private val SMALL_WORDS = listOf(
            FRENCH to setOf("le", "les", "des", "du", "et", "est", "dans", "pour", "sur", "avec", "une", "au", "aux", "ce", "cette", "qui", "leur", "contre", "son", "ses"),
            ENGLISH to setOf("the", "and", "of", "in", "is", "for", "with", "from", "this", "at", "their", "his", "her", "as", "by", "are"),
            OTHER to setOf("der", "die", "das", "und", "ist", "mit", "im", "auf", "gegen", "den"),
            OTHER to setOf("el", "los", "las", "y", "del", "con", "por", "una", "para", "contra", "en"),
            OTHER to setOf("il", "gli", "di", "della", "per", "che", "nel", "tra", "sono", "con"),
            OTHER to setOf("o", "os", "da", "do", "em", "com", "uma", "para", "na", "no", "e"),
            OTHER to setOf("het", "een", "van", "en", "op", "met", "voor", "zijn", "tegen", "naar"),
        )
    }
}

/** A channel that shows an event, and the programme it shows it in. */
class Broadcast(val channel: Channel, val programme: Programme, val language: BroadcastLanguage?, val origin: Origin = Origin.GUIDE) {
    /** What tells that the channel shows it, the surest first. */
    enum class Origin { GUIDE, CHANNEL_NAME, ANNOUNCED }
}

/** French first, then English, then the rest; in each language, the surest first. */
fun List<Broadcast>.bestFirst(): List<Broadcast> = sortedWith(compareBy({ it.language?.ordinal ?: 9 }, { it.origin }, { it.channel.title.lowercase() }))

/** Without the programmes that are over. All of them when none is left: a match can outlast its listing. */
fun List<Broadcast>.worthWatching(now: Long): List<Broadcast> = filter { it.programme.stop > now }.ifEmpty { this }

/** The channel a press on the event plays: only while the event is on, and null when no channel shows it. One already showing it goes before one that joins it later. */
fun SportEvent.liveChannel(broadcasts: List<Broadcast>, now: Long): Channel? {
    if (!isLive) return null
    return (broadcasts.firstOrNull { it.programme.isOn(now) } ?: broadcasts.worthWatching(now).firstOrNull())?.channel
}

/** What the guide says of one day: which channels name which events. */
class BroadcastFinder(airings: List<Pair<Channel, Programme>>, private val countries: Map<String, String?>, private val zone: ZoneId = ZoneId.systemDefault()) {
    private class Airing(val channel: Channel, val programme: Programme, val text: String)

    private val airings: List<Airing> = airings.mapNotNull { (channel, programme) ->
        val text = searchable(programme)
        if (REPLAYS.appears(text)) null else Airing(channel, programme, text)
    }
    /** Where each word is said, so an event only meets the airings that name it. */
    private val positions = HashMap<String, MutableList<Int>>().apply {
        this@BroadcastFinder.airings.forEachIndexed { i, airing -> airing.text.split(' ').forEach { if (it.isNotEmpty()) getOrPut(it) { ArrayList(2) }.let { list -> if (list.lastOrNull() != i) list += i } } }
    }

    /** Channels by event id, best first. */
    fun broadcasts(events: List<SportEvent>): Map<String, List<Broadcast>> {
        val found = HashMap<String, List<Broadcast>>()
        for (event in events) {
            val competition = event.competition ?: continue
            val names = MatchNames.of(event)
            val naming = if (names == null) saying(PhraseSet(competition.guideWords)) else saying(names.home.variants).filter { names.appear(it.text) }
            val shown = naming.filter { isOn(it.programme, event) }.map { Broadcast(it.channel, it.programme, BroadcastLanguage.of(countries[it.channel.id]) ?: BroadcastLanguage.spoken(it.programme.about)) }
            if (shown.isNotEmpty()) found[event.id] = shown.bestFirst()
        }
        return found
    }

    /** The airings of a competition no source lists, as events of their own. */
    fun airings(competition: Competition, now: Long): List<SportEvent> =
        saying(PhraseSet(competition.guideWords)).groupBy { "${TeamNames.folded(it.programme.title)}|${it.programme.start}" }.map { (key, group) ->
            val p = group[0].programme
            SportEvent("guide/${competition.id}/$key", competition.id, p.title, p.subtitle?.let(::Label), p.start, state = if (p.stop <= now) EventState.FINISHED else if (p.start <= now) EventState.LIVE else EventState.SCHEDULED, isRace = true)
        }.sortedWith(compareBy({ it.start }, { it.id }))

    private fun saying(phrases: PhraseSet): List<Airing> = phrases.firstWords.flatMapTo(sortedSetOf()) { positions[it].orEmpty() }.map { airings[it] }.filter { phrases.appears(it.text) }

    /** Whether the programme is on when the event starts. A studio show may open well before kick-off. */
    private fun isOn(programme: Programme, event: SportEvent): Boolean {
        if (!event.hasTime) return day(programme.start) == day(event.start)
        val kickOff = event.start + 20 * 60_000
        return programme.start <= kickOff && programme.stop > kickOff && programme.start > event.start - 3 * 3_600_000L
    }
    private fun day(time: Long) = Instant.ofEpochMilli(time).atZone(zone).toLocalDate()

    companion object {
        private val REPLAYS = PhraseSet(listOf("rediffusion", "rediff", "replay", "resume", "highlights", "best of"))
        private val SPORT = PhraseSet(Sport.entries.flatMap { it.guideWords } + Competition.all.flatMap { it.guideWords } + listOf("sport", "sports", "match", "live", "direct"))
        private val INITIALS = Regex("\\b(No|St|Jr|Mt)\\.\\s")
        private val SENTENCE = Regex("[.!?]\\s")

        /** A title of a match has a mark or a word between its teams, and other titles of sport say so: the rest is never read. */
        fun isWorthReading(programme: Programme): Boolean {
            val title = programme.title
            return listOf(" - ", " – ", "-", "/", " v", " @ ", " at ", " contre ").any { it in title || programme.subtitle?.contains(it) == true } || SPORT.appears(heading(programme))
        }

        private fun heading(p: Programme) = TeamNames.searchable(listOfNotNull(p.title, p.subtitle, p.category).joinToString(" "))
        /** A description only counts under a title that announces sport: the news also names teams. */
        private fun searchable(p: Programme): String {
            val heading = heading(p)
            val about = p.about ?: return heading
            if (!SPORT.appears(heading)) return heading
            return heading + TeamNames.searchable(INITIALS.replace(about, "$1 ").split(SENTENCE, limit = 2)[0])
        }
    }
}

/** The channels the guide says nothing of: those of the announced broadcasters, and those named after one event. */
class EventChannels(channels: List<Channel>, private val countries: Map<String, String?>) {
    private class Slot(val channel: Channel, val text: String)
    private val slots = ArrayList<Slot>()
    /** Best picture of each American station. The sources only announce American broadcasters. */
    private val american = HashMap<String, Pair<Channel, Int>>()
    /** The same for the channels whose country nothing tells. */
    private val unmarked = HashMap<String, Pair<Channel, Int>>()

    init {
        for (channel in channels) {
            val country = countries[channel.id]
            slot(channel, country)?.let(slots::add)
            val stations = when (country) { "us" -> american; null -> unmarked; else -> continue }
            if (!CountryLineup.isStation(channel)) continue
            val name = ChannelName.of(channel)
            if (name.station.isEmpty()) continue
            val quality = name.quality?.ordinal ?: -1
            val key = ORDER.key(name.station)
            if (quality > (stations[key]?.second ?: -2)) stations[key] = channel to quality
        }
    }

    /** Channels by event id, less the stations [known] already has. */
    fun broadcasts(events: List<SportEvent>, known: Map<String, List<Broadcast>>, now: Long): Map<String, List<Broadcast>> {
        val found = HashMap<String, List<Broadcast>>()
        for (event in events) if (event.hasTime) {
            val stations = known[event.id].orEmpty().mapTo(HashSet()) { station(it.channel) }
            val shown = (named(event, now).map { it to Broadcast.Origin.CHANNEL_NAME } + event.networks.mapNotNull(::channel).map { it to Broadcast.Origin.ANNOUNCED }).filter { stations.add(station(it.first)) }
            if (shown.isNotEmpty()) found[event.id] = shown.map { (channel, origin) -> broadcast(event, channel, origin) }
        }
        return found
    }

    /** The channel that carries a broadcaster, as the source writes it: "ESPN2", "USA Net", "FS1". */
    private fun channel(network: String): Channel? = ORDER.key(ChannelName(network).station).let { american[it] ?: unmarked[it] }?.first
    private fun station(channel: Channel) = "${ChannelName.of(channel).station}|${countries[channel.id].orEmpty()}"
    private fun named(event: SportEvent, now: Long): List<Channel> {
        // A name written for one event says nothing of another day.
        if (slots.isEmpty() || abs(event.start - now) >= 18 * 3_600_000L) return emptyList()
        val names = MatchNames.of(event) ?: return emptyList()
        return slots.filter { names.appear(it.text) }.map { it.channel }
    }

    /** The hours are the event's own. */
    private fun broadcast(event: SportEvent, channel: Channel, origin: Broadcast.Origin) = Broadcast(
        channel, Programme(event.start, event.start + (event.competition?.sport?.usualLength ?: 7_200_000), if (origin == Broadcast.Origin.CHANNEL_NAME) channel.title else ""),
        BroadcastLanguage.of(countries[channel.id]) ?: BroadcastLanguage.ENGLISH, origin,
    )

    private companion object {
        val ORDER = CountryOrder.of("us")
        val VERSUS = PhraseSet(listOf("vs", "v", "at"))
        fun slot(channel: Channel, country: String?): Slot? {
            if (BroadcastLanguage.of(country) == BroadcastLanguage.OTHER) return null
            val name = TeamNames.searchable(channel.provided)
            if (!VERSUS.appears(name) && '@' !in channel.provided) return null
            return Slot(channel, name + TeamNames.searchable(channel.group.orEmpty()))
        }
    }
}

/** Where an event was shown, kept once the guide no longer lists it. */
@kotlinx.serialization.Serializable
class BroadcastEntry(val channels: List<String>, val start: Long, val stop: Long) {
    override fun equals(other: Any?) = other is BroadcastEntry && other.channels == channels && other.start == start && other.stop == stop
    override fun hashCode() = start.hashCode()
}

/**
 * What can be seen of an event from its start, or again. A copy of the station that keeps its past stands in for one
 * that does not: [keeper] gives it.
 */
fun replays(event: SportEvent, title: String, broadcasts: List<Broadcast>, logged: BroadcastEntry?, find: (String) -> Channel?, keeper: (Channel) -> Channel?, now: Long): List<Pair<Channel, ReplayId>> {
    if (event.start >= now) return emptyList()
    val shown = broadcasts.map { Triple(it.channel, it.programme.start, it.programme.stop) }.ifEmpty { logged?.channels?.mapNotNull(find)?.map { Triple(it, logged.start, logged.stop) }.orEmpty() }
    return shown.mapNotNull { (channel, start, stop) -> keeper(channel)?.takeIf { it.archive?.covers(start, now) == true }?.let { channel to ReplayId(it.id, start, stop, title) } }
}
