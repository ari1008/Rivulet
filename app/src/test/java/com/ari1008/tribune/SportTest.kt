// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.alerts.KnownReleases
import com.ari1008.tribune.alerts.LikedTitle
import com.ari1008.tribune.alerts.PublicReleaseSource
import com.ari1008.tribune.alerts.Release
import com.ari1008.tribune.alerts.ReleaseWatch
import com.ari1008.tribune.alerts.SportAlerts
import com.ari1008.tribune.alerts.canBeFollowed
import com.ari1008.tribune.live.Channel
import com.ari1008.tribune.live.ChannelArchive
import com.ari1008.tribune.live.ChannelName
import com.ari1008.tribune.live.MultiviewLayout
import com.ari1008.tribune.live.Programme
import com.ari1008.tribune.sport.Broadcast
import com.ari1008.tribune.sport.BroadcastEntry
import com.ari1008.tribune.sport.BroadcastFinder
import com.ari1008.tribune.sport.BroadcastGuide
import com.ari1008.tribune.sport.BroadcastLanguage
import com.ari1008.tribune.sport.Competition
import com.ari1008.tribune.sport.Espn
import com.ari1008.tribune.sport.EspnFeed
import com.ari1008.tribune.sport.EuroLeagueFeed
import com.ari1008.tribune.sport.EventChannels
import com.ari1008.tribune.sport.EventState
import com.ari1008.tribune.sport.Follows
import com.ari1008.tribune.sport.HiddenScores
import com.ari1008.tribune.sport.Label
import com.ari1008.tribune.sport.MatchNames
import com.ari1008.tribune.sport.PhraseSet
import com.ari1008.tribune.sport.Sport
import com.ari1008.tribune.sport.SportDay
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportJson
import com.ari1008.tribune.sport.SportTeam
import com.ari1008.tribune.sport.SportsDbFeed
import com.ari1008.tribune.sport.SportsHttp
import com.ari1008.tribune.sport.TeamNames
import com.ari1008.tribune.sport.liveChannel
import com.ari1008.tribune.sport.replays
import com.ari1008.tribune.sport.sportDate
import com.ari1008.tribune.sport.worthWatching
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.time.LocalDate

class SportTest {
    private val kickOff = 1_800_000_000_000L
    private val minute = 60_000L
    private val hour = 60 * minute
    private val day = 24 * hour

    private fun channel(name: String, folder: String? = null, archive: ChannelArchive? = null) = Channel(name, name, null, folder, null, listOf(name), archive = archive)
    private fun countries(channels: List<Channel>) = channels.associate { it.id to (ChannelName.of(it).country) }
    private fun team(name: String, competition: String, short: String = name) = SportTeam(name, competition, name, short)
    private fun match(competition: String, home: String, away: String, state: EventState = EventState.SCHEDULED, start: Long = kickOff, id: String = "m", networks: List<String> = emptyList()) =
        SportEvent(id, competition, start = start, state = state, sides = listOf(home, away).map { SportEvent.Side(team(it, competition)) }, networks = networks)

    private fun finder(titles: Map<String, String>, start: Long, length: Long = 2 * hour + 10 * minute): BroadcastFinder {
        val channels = titles.keys.map { channel(it) }
        val known = countries(channels)
        return BroadcastFinder(BroadcastGuide.stations(channels, known).map { it to Programme(start - 10 * minute, start - 10 * minute + length, titles.getValue(it.id)) }, known)
    }
    private fun shown(event: SportEvent, titles: Map<String, String>, start: Long = kickOff) = finder(titles, start).broadcasts(listOf(event))[event.id].orEmpty().map { it.channel.id }

    // Channels, from the guide

    @Test fun `French titles name the match`() {
        val match = match("ligue-1", "Paris Saint-Germain", "Marseille")
        assertEquals(listOf("FR: CANAL+ FHD"), shown(match, mapOf("FR: CANAL+ FHD" to "Football : PSG - OM")))
        assertEquals(listOf("FR: CANAL+ FHD"), shown(match, mapOf("FR: CANAL+ FHD" to "Football : Paris-SG / Marseille")))
        assertEquals(emptyList<String>(), shown(match, mapOf("FR: CANAL+ FHD" to "Football : PSG - Lens")))
    }

    @Test fun `another sport of the same clubs is not the match`() {
        val guide = mapOf("FR: BEIN 1" to "Handball : PSG - Nantes")
        assertEquals(emptyList<String>(), shown(match("ligue-1", "Paris Saint-Germain", "Nantes"), guide))
        assertEquals(listOf("FR: BEIN 1"), shown(match("starligue", "Paris Saint-Germain Handball", "HBC Nantes"), guide))
    }

    @Test fun `short names are whole words, replays and other hours are left out`() {
        val match = match("ligue-1", "Lyon", "Lens")
        assertEquals(emptyList<String>(), shown(match, mapOf("FR: BEIN 1" to "Football : Lens - Brest")))
        assertEquals(emptyList<String>(), shown(match, mapOf("FR: BEIN 1" to "Football : Lyon - Lens (Rediffusion)")))
        assertEquals(emptyList<String>(), shown(match, mapOf("FR: BEIN 1" to "Football : Lyon - Lens"), kickOff + 3 * hour))
    }

    @Test fun `French comes first, one station counts once, other languages are left out`() {
        val match = match("ligue-1", "Lyon", "Lens")
        assertEquals(listOf("FR: BEIN 1 4K", "UK: TNT SPORTS 1"), shown(match, mapOf("UK: TNT SPORTS 1" to "Lyon v Lens", "FR: BEIN 1 HD" to "Football : Lyon - Lens", "FR: BEIN 1 4K" to "Football : Lyon - Lens")))
        assertEquals(emptyList<String>(), shown(match, mapOf("DE: SKY SPORT 1" to "Lyon - Lens", "BG| DIEMA SPORT 3 4K" to "Lyon - Lens")))
    }

    @Test fun `a race is found by its competition, and enduro in the guide alone`() {
        val race = SportEvent("r", "formula-1", "Bahrain GP", Label("Race"), kickOff, state = EventState.SCHEDULED, isRace = true)
        assertEquals(listOf("FR: CANAL+ SPORT"), shown(race, mapOf("FR: CANAL+ SPORT" to "Formule 1 : Grand Prix de Bahreïn", "FR: M6" to "Turbo")))
        val finder = finder(mapOf("FR: AUTOMOTO" to "Enduro : Championnat du monde"), kickOff)
        val events = finder.airings(Competition.of("enduro")!!, kickOff)
        assertEquals(listOf("Enduro : Championnat du monde"), events.map { it.title })
        assertEquals(EventState.LIVE, events[0].state)
        assertEquals(listOf("FR: AUTOMOTO"), finder.broadcasts(events)[events[0].id]?.map { it.channel.id })
    }

    @Test fun `the news naming both teams is not the match`() {
        val match = match("ligue-1", "Lyon", "Lens")
        fun count(title: String): Int { val c = channel("FR: TF1"); return BroadcastFinder(listOf(c to Programme(kickOff, kickOff + 2 * hour, title, about = "Lyon reçoit Lens ce soir. Brest suivra.")), mapOf(c.id to "fr")).broadcasts(listOf(match))["m"].orEmpty().size }
        assertEquals(0, count("Journal"))
        assertEquals(1, count("Football"))
        assertTrue(BroadcastFinder.isWorthReading(Programme(0, 1, "Lyon - Lens")))
        assertFalse(BroadcastFinder.isWorthReading(Programme(0, 1, "Journal", about = "Lyon - Lens")))
    }

    @Test fun `text is folded, and phrases are whole words`() {
        assertEquals("st louis blues wild hd", TeamNames.folded("  St. Louis: Blues-Wild (HD)!"))
        assertEquals("bahrein equipe 2", TeamNames.folded("Bahreïn / Équipe 2"))
        val phrases = PhraseSet(listOf("ligue 1", "nba"))
        fun says(text: String) = phrases.appears(TeamNames.searchable(text))
        assertTrue(says("Foot : Ligue 1")); assertTrue(says("NBA Live"))
        assertFalse(says("Ligue 10")); assertFalse(says("WNBA")); assertFalse(says(""))
    }

    @Test fun `a description tells the language when it says enough`() {
        assertEquals(BroadcastLanguage.FRENCH, BroadcastLanguage.spoken("Les Lyonnais reçoivent Lens dans le cadre de la Ligue 1."))
        assertEquals(BroadcastLanguage.ENGLISH, BroadcastLanguage.spoken("Live coverage of the match from the Etihad, with analysis."))
        assertEquals(BroadcastLanguage.OTHER, BroadcastLanguage.spoken("Der FC Bayern spielt gegen Dortmund, und das ist ein Klassiker im Stadion."))
        assertNull(BroadcastLanguage.spoken("Lyon - Lens"))
    }

    @Test fun `a programme that is over gives way to ones still on`() {
        val event = match("nba", "Cavaliers", "Knicks")
        val over = finder(mapOf("Early" to "NBA: Cavaliers v Knicks"), kickOff - hour).broadcasts(listOf(event)).getValue("m")
        val on = finder(mapOf("Late" to "NBA: Cavaliers v Knicks"), kickOff).broadcasts(listOf(event)).getValue("m")
        assertEquals(listOf("Late"), (over + on).worthWatching(kickOff + 90 * minute).map { it.channel.id })
        assertEquals(listOf("Early"), over.worthWatching(kickOff + 90 * minute).map { it.channel.id })
    }

    @Test fun `a press plays a live match, on a channel already showing it`() {
        fun on(id: String, from: Long, to: Long) = Broadcast(channel(id), Programme(kickOff + from * minute, kickOff + to * minute, id), null)
        val live = match("ligue-1", "A", "B", EventState.LIVE)
        assertEquals("fr", live.liveChannel(listOf(on("fr", -60, 60), on("en", -60, 60)), kickOff)?.id)
        assertEquals("on", live.liveChannel(listOf(on("later", 10, 90), on("on", -30, 90)), kickOff)?.id)
        assertEquals("fr", live.liveChannel(listOf(on("fr", -120, -5)), kickOff)?.id)
        assertNull(live.liveChannel(emptyList(), kickOff))
        for (state in EventState.entries - EventState.LIVE) assertNull(live.copy(state = state).liveChannel(listOf(on("fr", -60, 60)), kickOff))
    }

    // Channels, from their names and the announced networks

    private fun bowl(vararg networks: String) = SportEvent("m", "ncaa-football", start = kickOff, state = EventState.LIVE, networks = networks.asList(),
        sides = listOf(team("Tulane Green Wave", "ncaa-football", "Tulane"), team("Wyoming Cowboys", "ncaa-football", "Wyoming")).map { SportEvent.Side(it) })
    private fun announced(event: SportEvent, channels: List<Channel>, known: List<Broadcast> = emptyList(), now: Long = kickOff) =
        EventChannels(channels, countries(channels)).broadcasts(listOf(event), mapOf("m" to known), now)["m"].orEmpty().map { it.channel.id }

    @Test fun `the announced broadcaster is the American station, in its best picture`() {
        assertEquals(listOf("US| ESPN FHD"), announced(bowl("ESPN"), listOf("NL| ESPN", "US| ESPN HD", "US| ESPN FHD", "US| ESPN 2 HD").map { channel(it) }))
        assertEquals(emptyList<String>(), announced(bowl("ESPN"), listOf(channel("NL| ESPN"))))
        assertEquals(listOf("ESPN HD"), announced(bowl("ESPN"), listOf(channel("ESPN HD", "US| SPORTS"))))
        val names = listOf("US| USA NETWORK", "US| FOX SPORTS 1", "US| CBS SPORTS NETWORK")
        assertEquals(names, announced(bowl("USA Net", "FS1", "CBSSN"), names.map { channel(it) }))
        val espn = channel("US| ESPN HD")
        assertEquals(emptyList<String>(), announced(bowl("ESPN"), listOf(espn), listOf(Broadcast(espn, Programme(0, 1, ""), null))))
    }

    @Test fun `a channel named after the match is found, on its day`() {
        val channels = listOf("US| ESPN+ 12: Tulane vs Wyoming", "US| ESPN+ 13: Tulane vs Army", "US| BASKETBALL: Tulane vs Wyoming").map { channel(it) }
        assertEquals(listOf(channels[0].id), announced(bowl(), channels))
        assertEquals(emptyList<String>(), announced(bowl(), channels, now = kickOff - 3 * day))
        val names = MatchNames.of(bowl())!!
        assertTrue(names.appear(TeamNames.searchable("Bowl Football: Tulane vs. Wyoming")))
        assertFalse(names.appear(TeamNames.searchable("Basketball: Tulane vs. Wyoming")))
    }

    @Test fun `what is over is found again in an archive, from the guide or from the log`() {
        val kept = channel("FR| BEIN SPORTS 1 HD", archive = ChannelArchive(2))
        val best = channel("FR| BEIN SPORTS 1 4K")
        val now = kickOff + 3 * hour
        val event = match("ligue-1", "Lyon", "Lens", EventState.FINISHED)
        val on = Broadcast(best, Programme(kickOff - 10 * minute, kickOff + 2 * hour, "Football"), BroadcastLanguage.FRENCH)
        assertEquals(listOf(kept.id), replays(event, "x", listOf(on), null, { null }, { kept }, now).map { it.second.channel })
        assertEquals(0, replays(event, "x", listOf(on), null, { null }, { null }, now).size)
        val entry = BroadcastEntry(listOf(kept.id), kickOff, kickOff + 2 * hour)
        assertEquals(1, replays(event, "x", emptyList(), entry, { kept }, { it }, now).size)
        assertEquals(0, replays(event, "x", emptyList(), entry, { kept }, { it }, now + 5 * day).size)
        assertEquals(0, replays(event, "x", emptyList(), entry, { kept }, { it }, kickOff - hour).size)
    }

    // Sources

    private fun event(json: String) = SportJson.decodeFromString(Espn.Event.serializer(), json)

    @Test fun `ESPN puts the home team first, and what cannot be read is skipped`() {
        val board = SportJson.decodeFromString(Espn.Board.serializer(), """
        {"events": [
          {"id": "1", "date": "2026-12-12T16:15Z", "competitions": [{"id": "1", "status": {"type": {"state": "post"}}, "competitors": [
            {"homeAway": "away", "score": "0", "winner": false, "team": {"id": "6851", "displayName": "Paris FC"}},
            {"homeAway": "home", "score": {"displayValue": "2"}, "winner": true, "team": {"id": "160", "displayName": "Paris Saint-Germain", "shortDisplayName": "PSG"}}]}]},
          {"nothing": 7}, 12, {"id": "2", "competitions": []}]}""")
        val events = board.events.flatMap { EspnFeed.events(it, Competition.of("ligue-1")!!) }
        assertEquals(1, events.size)
        assertEquals(listOf("PSG", "Paris FC"), events[0].sides.map { it.team.shortName })
        assertEquals(listOf("2", "0"), events[0].sides.map { it.score })
        assertEquals(EventState.FINISHED, events[0].state)
        assertEquals("espn/soccer/160", events[0].home?.team?.id)
    }

    @Test fun `a coming match has no score, and an unknown list of broadcasters costs nothing`() {
        fun read(fields: String) = EspnFeed.events(event("""{"id": "1", "date": "2027-01-03T19:45Z", "competitions": [{$fields, "status": {"type": {"state": "pre"}}, "competitors": [
          {"homeAway": "home", "score": "0", "team": {"id": "1"}}, {"homeAway": "away", "score": "0", "team": {"id": "2"}}]}]}"""), Competition.of("ncaa-football")!!).single()
        val both = read(""""broadcasts": [{"market": "national", "names": ["ESPN"]}], "geoBroadcasts": [{"media": {"shortName": "ESPN"}}, {"media": {"shortName": "ESPN+"}}]""")
        assertEquals(listOf(null, null), both.sides.map { it.score })
        assertEquals(listOf("ESPN", "ESPN+"), both.networks)
        assertEquals(emptyList<String>(), read(""""broadcasts": "ESPN"""").networks)
    }

    @Test fun `a day in Paris covers two of ESPN's`() {
        val from = sportDate("2026-12-21T23:00Z")!!
        assertEquals(listOf("20261221", "20261222"), EspnFeed.dates(from, from + day, false))
        assertEquals(listOf("202612"), EspnFeed.dates(from, from + day, true))
        assertEquals(listOf("202612", "202701"), EspnFeed.dates(from, from + 20 * day, true))
    }

    @Test fun `live clocks name the period`() {
        fun clock(json: String, competition: String) = EspnFeed.clock(SportJson.decodeFromString(Espn.Status.serializer(), json), Competition.of(competition)!!)
        val playing = """{"displayClock": "8:01", "period": 2, "type": {"name": "STATUS_IN_PROGRESS", "state": "in", "shortDetail": "8:01 - 2nd"}}"""
        assertEquals(Label(id = R.string.clock_quarter, number = 2, more = "8:01"), clock(playing, "nba"))
        assertEquals(Label(id = R.string.clock_half, number = 2, more = "8:01"), clock(playing, "ncaa-basketball"))
        assertEquals(Label(id = R.string.clock_end_quarter, number = 3), clock("""{"displayClock": "0.0", "period": 3, "type": {"name": "STATUS_END_PERIOD"}}""", "nba"))
        assertEquals(Label("63'"), clock("""{"displayClock": "63'", "period": 2, "type": {"name": "STATUS_SECOND_HALF", "shortDetail": "63'"}}""", "ligue-1"))
        assertEquals(Label(id = R.string.clock_half_time), clock("""{"displayClock": "45'", "period": 1, "type": {"name": "STATUS_HALFTIME"}}""", "ligue-1"))
    }

    @Test fun `tables and recaps are read`() {
        val tables = EspnFeed.tables(SportJson.decodeFromString(Espn.Standings.serializer(), """{"children": [{"name": "Ligue 1", "standings": {"entries": [
          {"team": {"id": "2", "displayName": "OM"}, "stats": [{"type": "rank", "displayValue": "2"}, {"type": "points", "displayValue": "30"}, {"type": "total", "displayValue": "LWWLW"}]},
          {"team": {"id": "160", "displayName": "PSG"}, "stats": [{"type": "rank", "displayValue": "1"}, {"type": "points", "displayValue": "40"}, {"type": "total", "displayValue": "12-4-0"}, {"type": "pointdifferential", "displayValue": "+30"}]}]}}]}"""), Competition.of("ligue-1")!!)
        assertEquals("", tables.single().name)
        assertEquals(listOf("PSG" to "40", "OM" to "30"), tables[0].rows.map { it.team.name to it.points })
        assertEquals(listOf("12-4-0", null), tables[0].rows.map { it.record })
        val match = match("ligue-1", "espn/soccer/160", "espn/soccer/2", EventState.FINISHED)
        val recap = EspnFeed.recap(SportJson.decodeFromString(Espn.Summary.serializer(), """{"keyEvents": [
          {"id": "1", "type": {"type": "goal"}, "scoringPlay": true, "clock": {"displayValue": "12'"}, "team": {"id": "160"}, "participants": [{"athlete": {"displayName": "Dembélé"}}]},
          {"id": "2", "type": {"type": "red-card"}, "clock": {"displayValue": "80'"}, "team": {"id": "2"}}, {"id": "3", "scoringPlay": true, "shootout": true}, {"id": "4", "type": {"type": "kickoff"}}],
          "boxscore": {"teams": [{"team": {"id": "2"}, "statistics": [{"name": "possessionPct", "displayValue": "40"}]}, {"team": {"id": "160"}, "statistics": [{"name": "possessionPct", "displayValue": "60"}, {"name": "totalShots", "displayValue": "9"}]}]}}"""), match)
        assertEquals(listOf("Dembélé" to true, null to false), recap.moments.map { it.player to it.isHome })
        assertEquals(listOf("60 %" to "40 %"), recap.figures.map { it.home to it.away })
    }

    @Test fun `TheSportsDB tells played from coming`() {
        val now = sportDate("2026-12-22T10:00Z")!!
        val events = SportJson.decodeFromString(SportsDbFeed.Answer.serializer(), """{"events": [
          {"idEvent": "1", "strTimestamp": "2026-12-22T19:00:00", "strTime": "19:00:00", "idHomeTeam": "1", "strHomeTeam": "HBC Nantes", "idAwayTeam": "2", "strAwayTeam": "Paris Saint-Germain Handball"},
          {"idEvent": "2", "strTimestamp": "2026-12-20T19:00:00", "strTime": "19:00:00", "idHomeTeam": "1", "strHomeTeam": "HBC Nantes", "idAwayTeam": "2", "strAwayTeam": "X", "intHomeScore": "32", "intAwayScore": "26"}]}""")
            .events!!.mapNotNull { SportsDbFeed.event(it, Competition.of("starligue")!!, now) }
        assertEquals(listOf(EventState.SCHEDULED, EventState.FINISHED), events.map { it.state })
        assertEquals("Paris Saint-Germain", events[0].away?.team?.shortName)
        assertEquals(true, events[1].home?.isWinner)
        assertNull(SportJson.decodeFromString(SportsDbFeed.Answer.serializer(), """{"events": null}""").events)
    }

    @Test fun `the EuroLeague's game is live between its start and its result`() {
        val game = SportJson.decodeFromString(EuroLeagueFeed.Game.serializer(), """{"identifier": "E2026_1", "round": 15, "roundName": "Round 15", "played": false, "utcDate": "2026-12-22T19:30:00Z",
          "local": {"club": {"code": "PRS", "name": "Paris Basketball", "abbreviatedName": "Paris"}, "score": 40}, "road": {"club": {"code": "MAD", "name": "Real Madrid"}, "score": 38}}""")
        val start = sportDate("2026-12-22T19:30:00Z")!!
        val league = Competition.of("euroleague")!!
        assertEquals(EventState.SCHEDULED, EuroLeagueFeed.event(game, league, start - 1)?.state)
        val live = EuroLeagueFeed.event(game, league, start + hour)!!
        assertEquals(EventState.LIVE to "40", live.state to live.home?.score)
        assertEquals(2026, EuroLeagueFeed.seasonStart(start)); assertEquals(2026, EuroLeagueFeed.seasonStart(start + 60 * day))
    }

    @Test fun `requests are shared, kept, and an old answer beats an error`() = runBlocking {
        MockWebServer().use { server ->
            server.start()
            server.enqueue(MockResponse(body = "[1]")); server.enqueue(MockResponse(code = 500)); server.enqueue(MockResponse(code = 500))
            val numbers = ListSerializer(Int.serializer())
            val http = SportsHttp(OkHttpClient())
            val address = server.url("/a").toString()
            val both = listOf(async { http.json(address, numbers, 0) }, async { http.json(address, numbers, 0) }).map { it.await() }
            assertEquals(listOf(listOf(1), listOf(1)), both)
            assertEquals(1, server.requestCount)
            assertEquals(listOf(1), http.json(address, numbers, 60_000))
            assertEquals(2, server.requestCount)
            val strict = SportsHttp(OkHttpClient(), reusesOldAnswers = false)
            assertTrue(runCatching { strict.json(address, numbers, 0) }.exceptionOrNull() is IOException)
        }
    }

    // Follows, days and hidden scores

    @Test fun `what is followed comes first`() {
        val mine = match("ligue-1", "A", "B", id = "a")
        val state = SportDay(LocalDate.now(), mapOf("ligue-1" to listOf(mine, match("ligue-1", "C", "D", EventState.LIVE, id = "b")), "nba" to listOf(match("nba", "E", "F", id = "c")), "nfl" to emptyList()))
        assertEquals(listOf("ligue-1", "nba"), state.sections(null, Follows()).map { it.competition.id })
        assertEquals(listOf("b", "a"), state.sections(Sport.FOOTBALL, Follows()).single().events.map { it.id })
        assertEquals(listOf("nba", "ligue-1"), state.sections(null, Follows(competitions = listOf("nba"))).map { it.competition.id })
        assertEquals(emptyList<String>(), state.highlights(Follows()).map { it.id })
        assertEquals(listOf("a"), state.highlights(Follows(listOf(mine.home!!.team))).map { it.id })
        assertEquals(listOf("a", "b"), state.highlights(Follows(listOf(mine.home!!.team), listOf("ligue-1"))).map { it.id })
        val kept = SportJson.decodeFromString(Follows.serializer(), SportJson.encodeToString(Follows.serializer(), Follows().toggled(mine.home!!.team).toggled(Competition.of("wec")!!)))
        assertTrue(kept.has(mine.home!!.team)); assertTrue(kept.has(Competition.of("wec")!!))
        assertTrue(kept.toggled(mine.home!!.team).teams.isEmpty())
    }

    @Test fun `nothing of a hidden result is left`() {
        fun side(name: String, score: String, wins: Boolean) = SportEvent.Side(team(name, "ligue-1"), score, wins, listOf("1", "2"))
        fun event(state: EventState, isRace: Boolean = false) = SportEvent("e", "ligue-1", "Cup", Label("Final"), kickOff, state = state, clock = Label("104'"), sides = listOf(side("A", "3", true), side("B", "2", false)), isRace = isRace)
        assertEquals("3", HiddenScores().shown(event(EventState.FINISHED)).home?.score)
        val hidden = HiddenScores(isOn = true)
        for (state in listOf(EventState.LIVE, EventState.FINISHED)) {
            val shown = hidden.shown(event(state))
            assertEquals(listOf("A", "B"), shown.sides.map { it.team.id })
            assertTrue(shown.sides.all { it.score == null && !it.isWinner && it.periods.isEmpty() })
            assertNull(shown.clock); assertEquals(state, shown.state)
        }
        assertTrue(hidden.shown(event(EventState.FINISHED, isRace = true)).sides.isEmpty())
        assertFalse(hidden.hides(event(EventState.SCHEDULED)))
        val seen = hidden.revealing("old", kickOff - 90 * day).revealing("e", kickOff)
        assertFalse(seen.hides(event(EventState.FINISHED)))
        assertEquals(setOf("e"), seen.revealed.keys)
        assertTrue(seen.hiding("e").hides(event(EventState.FINISHED)))
    }

    // Alerts

    private fun plan(events: List<SportEvent>, languages: List<BroadcastLanguage?>, follows: Follows = Follows()) = SportAlerts.plan(
        events, events.associate { it.id to languages.mapIndexed { i, l -> Broadcast(channel("C$i"), Programme(0, 0, ""), l) } }, follows, kickOff, { it.id }, { _, channels -> channels.joinToString() })

    @Test fun `only French and English channels make an alert, ten minutes before`() {
        val match = match("ligue-1", "A", "B", start = kickOff + hour)
        assertEquals(listOf(kickOff + 50 * minute), plan(listOf(match), listOf(BroadcastLanguage.FRENCH)).map { it.at })
        assertEquals("C1, C2", plan(listOf(match), listOf(null, BroadcastLanguage.FRENCH, BroadcastLanguage.ENGLISH)).single().text)
        assertTrue(plan(listOf(match), listOf(BroadcastLanguage.OTHER, null)).isEmpty())
        assertTrue(plan(listOf(match.copy(start = kickOff + 5 * minute)), listOf(BroadcastLanguage.FRENCH)).isEmpty())
        assertTrue(plan(listOf(match.copy(hasTime = false)), listOf(BroadcastLanguage.FRENCH)).isEmpty())
    }

    @Test fun `followed teams win when there are too many`() {
        val mine = match("ligue-1", "mine", "x", start = kickOff + 2 * hour, id = "mine")
        val alerts = plan(List(40) { match("ligue-1", "a$it", "b$it", start = kickOff + hour, id = "l$it") } + mine, listOf(BroadcastLanguage.FRENCH), Follows(listOf(mine.home!!.team)))
        assertEquals(40, alerts.size)
        assertEquals("mine", alerts.first().id)
    }

    private val show = LikedTitle(true, "Severance", "tt1")
    private fun season(number: Int, date: String? = null) = Release("tt1/season/$number", "Severance", number, "Severance", date)

    @Test fun `a title just liked brings no news, a new season or a date does, once`() = runBlocking {
        var answer: List<Release>? = listOf(season(2))
        val watch = ReleaseWatch { answer ?: throw IOException() }
        val now = sportDate("2027-01-10T10:00Z")!!
        val today = LocalDate.of(2027, 1, 10)
        val (first, none) = watch.check(listOf(show), KnownReleases(), now)
        assertTrue(none.isEmpty()); assertEquals(listOf("tt1/season/2"), first.coming(today).map { it.id })
        answer = listOf(season(3))
        val (second, news) = watch.check(listOf(show), first, now)
        assertEquals(listOf("tt1/season/3"), news.map { it.id })
        assertTrue(watch.check(listOf(show), second, now).second.isEmpty())
        // A source that fails forgets nothing.
        answer = null
        val (failed, silent) = watch.check(listOf(show), second, now)
        assertTrue(silent.isEmpty()); assertEquals(second.known, failed.known)
        answer = listOf(season(3, "2027-02-14"))
        assertEquals(1, watch.check(listOf(show), failed, now).second.size)
        // Already out: nothing to tell.
        answer = listOf(season(4, "2027-01-02"))
        val (over, late) = watch.check(listOf(show), failed, now)
        assertTrue(late.isEmpty()); assertTrue(over.coming(today).isEmpty())
    }

    @Test fun `TVmaze and Wikidata are read`() {
        val seasons = SportJson.decodeFromString(ListSerializer(PublicReleaseSource.Season.serializer()), """[{"number": 1, "premiereDate": "2022-02-18"}, {"number": 2, "premiereDate": null}]""")
        assertEquals(listOf("tt1/season/2"), PublicReleaseSource.releases(seasons, show).map { it.id })
        assertTrue(PublicReleaseSource.releases(seasons.take(1), show).isEmpty())
        val answer = SportJson.decodeFromString(PublicReleaseSource.Answer.serializer(), """{"results": {"bindings": [
          {"next": {"value": "http://www.wikidata.org/entity/Q1"}, "nextLabel": {"value": "Dune 2"}, "date": {"value": "2024-02-27T00:00:00Z"}},
          {"next": {"value": "http://www.wikidata.org/entity/Q2"}, "nextLabel": {"value": "Q2"}}]}}""")
        val sequels = PublicReleaseSource.releases(answer, LikedTitle(false, "Dune", "tt2"))
        assertEquals(listOf("tt2/sequel/Q1"), sequels.map { it.id })
        assertNotNull(sequels[0].day)
    }

    @Test fun `only a match with scores of its own goes in the notifications`() {
        assertTrue(match("ligue-1", "A", "B", EventState.LIVE).canBeFollowed(kickOff))
        assertTrue(match("ligue-1", "A", "B").canBeFollowed(kickOff - 3 * hour))
        assertFalse(match("ligue-1", "A", "B").canBeFollowed(kickOff - 5 * hour))
        assertFalse(match("starligue", "A", "B", EventState.LIVE).canBeFollowed(kickOff))
        assertFalse(match("ligue-1", "A", "B", EventState.FINISHED).canBeFollowed(kickOff))
    }

    // Several channels at once

    @Test fun `the pictures are as large as they fit and never overlap`() {
        for ((width, height) in listOf(960f to 540f, 400f to 800f, 800f to 400f, 1280f to 800f)) for (count in 1..4) for (main in listOf(null) + (0 until count)) {
            val frames = MultiviewLayout.frames(count, main, width, height, 8f)
            assertEquals(count, frames.size)
            for (f in frames) {
                assertTrue(f.x >= -0.5f && f.y >= -0.5f && f.x + f.width <= width + 0.5f && f.y + f.height <= height + 0.5f)
                assertEquals(16f / 9f, f.width / f.height, 0.01f)
            }
            for (i in frames.indices) for (j in 0 until i) { val a = frames[i]; val b = frames[j]; assertTrue(a.x + a.width <= b.x + 0.5f || b.x + b.width <= a.x + 0.5f || a.y + a.height <= b.y + 0.5f || b.y + b.height <= a.y + 0.5f) }
            if (main != null && count > 1) assertEquals(frames.maxOf { it.width }, frames[main].width, 0.01f)
        }
        assertEquals(2, MultiviewLayout.frames(4, null, 960f, 540f, 0f).map { it.x }.distinct().size)
    }
}
