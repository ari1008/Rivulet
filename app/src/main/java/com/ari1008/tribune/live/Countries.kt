// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import java.text.Collator
import java.util.Locale

/**
 * The order viewers of a country know their channels in: its numbering, or its main networks where numbers vary. What a
 * list leaves out keeps the provider's order, after it.
 */
class CountryOrder private constructor(private val country: String?) {
    class Place(val rank: Int, val name: String)

    private val places: Map<String, Place> = LISTS[country]?.split(',')?.flatMapIndexed { rank, entry ->
        val names = entry.split('=').map { it.trim() }
        names.map { ChannelName(it).station to Place(rank, names[0]) }
    }?.toMap().orEmpty()

    fun place(station: String): Place? = places[station]

    /** The same for every name of one station. American networks run an eastern feed, the one meant when nothing is said, and one per city. */
    fun key(station: String): String {
        if (country != "us") return place(station)?.let { "#${it.rank}" } ?: station
        val bare = if (station.endsWith("east") && station != "east") station.dropLast(4) else station
        val local = local(bare)
        return (place(station) ?: place(bare) ?: local?.let(::place))?.let { "#${it.rank}" } ?: local ?: bare
    }

    /** Whether [station] is one of this country's, as far as its name alone tells. */
    fun has(station: String) = place(station) != null || (country == "us" && local(station) != null)

    private fun local(station: String): String? = LOCAL.matchEntire(station)?.let { it.groupValues[1] + it.groupValues[2] }

    companion object {
        private val LOCAL = Regex("(abc|cbs|nbc|fox)\\d*(?:news)?([a-z]{4,})")
        private val orders = java.util.concurrent.ConcurrentHashMap<String, CountryOrder>()
        fun of(country: String?): CountryOrder = orders.getOrPut(country.orEmpty()) { CountryOrder(country) }
        val countries: Set<String> get() = LISTS.keys

        /** Stations in order, each with the other names lists give it after "=". */
        private val LISTS = mapOf(
    // The numbers in force since June 2025. Canal+ left them then: it keeps the fourth place it had for
    // forty years, and its other channels follow, with the sport ones first.
    "fr" to """
        TF1, France 2, France 3, Canal+, France 4, France 5, M6, Arte, LCP = LCP 100% = LCP Public Sénat = Public Sénat,
        W9, TMC, TFX, Gulli, BFM TV = BFM, CNews, LCI, franceinfo = France Info TV, CStar, T18, NOVO19 = NOVO 19,
        TF1 Séries Films = TF1 Series, L'Équipe, 6ter, RMC Story, RMC Découverte, RMC Life, Chérie 25, Paris Première,
        Canal+ Sport, Canal+ Foot, Canal+ Sport 360, Canal+ Cinéma = Canal+ Cinéma(s), Canal+ Grand Écran,
        Canal+ Box Office, Canal+ Séries, Canal+ Docs, Canal+ Kids, beIN Sports 1, beIN Sports 2, beIN Sports 3,
        Ligue 1+, RMC Sport 1, RMC Sport 2, Eurosport 1, Eurosport 2, Infosport+
        """,
    "gb" to """
        BBC One = BBC 1 = BBC One Lon = BBC One London, BBC Two = BBC 2, ITV1 = ITV, Channel 4, 5 = Channel 5, ITV2, BBC Three = BBC 3 / CBBC,
        BBC Four = BBC 4 / CBeebies, ITV3, Sky Mix, TLC, E4, Film4, Quest, More4, U&Dave = Dave = U and Dave, U&Drama = Drama = U and Drama,
        5USA, U&W, ITV4, U&Yesterday = Yesterday, ITV Quiz, E4 Extra, 5Star = 5 Star, Sky Arts, DMAX, Quest Red, Legend,
        Sky Sports Main Event = Sky Sports Main Events = SkySpMainEv = SkySpMainEvHD, Sky Sports Premier League = SkySp PL,
        Sky Sports Football = SkySp Fball, Sky Sports F1 = SkySp F1, Sky Sports Cricket = SkySpCricket, Sky Sports Golf = SkySp Golf,
        Sky Sports Tennis = SkySp Tennis, Sky Sports Action = SkySp Action, Sky Sports Arena, Sky Sports Mix = SkySp Mix,
        Sky Sports Racing = SkySp Racing, Sky Sports News = SkySp News, TNT Sports 1, TNT Sports 2, TNT Sports 3, TNT Sports 4,
        Premier Sports 1, Premier Sports 2, Sky Atlantic, Sky One, Sky Max, Sky Witness, Sky Showcase, Sky Comedy, Sky Crime,
        Sky Documentaries, Sky Nature, Sky History, Comedy Central, Gold, Alibi, Sky Cinema Premiere = Sky Cinema Premier = Sky Premiere,
        Sky Cinema Hits, Sky Cinema Greats = Sky Greats, Sky Cinema Action = Sky Action, Sky Cinema Comedy,
        Sky Cinema Family = Sky Family, Sky Cinema Drama = Sky Drama, Sky Cinema Thriller = Sky Thriller, BBC News, Sky News, GB News
        """,
    // Numbers change with the city and the cable company: the broadcast networks, with their New York stations,
    // then sport, entertainment, films, news and children's channels.
    "us" to """
        ABC = ABC National Feed = ABC 7 New York = ABC7 New York = ABC 7 New York NY (WABC) = ABC New York, CBS = CBS Streaming East feed = CBS 2 New York NY (WCBS) = A3 New York 02 WCBS CBS = CBS New York,
        NBC = NBC East Stream = NBC 4 New York NY (WNBC) = NBC New York, FOX = FOX 5 New York NY (WNYW) = A3 New York 05 WNYW FOX New York = FOX New York,
        The CW = CW = CW PIX11 (WPIX) New York, PBS = PBS Stream = PBS NY | New York (WNET), ION = ION Television,
        ESPN, ESPN2, ESPNU, ESPNews, SEC Network = SECN, ACC Network = ACCN, Big Ten Network = BTN,
        FOX Sports 1 = FS1 = FS1 Fox Sports 1, FOX Sports 2 = FS2 = FS2 Fox Sports 2, CBS Sports Network = CBSSN, NBC Sports = NBC Sports Network = NBCSN,
        NFL Network = NFL Net, NFL RedZone, NBA TV, MLB Network, NHL Network, Golf Channel = NBC Golf, Tennis Channel,
        beIN Sports, YES Network = YES, MSG = Madison Square Garden, SportsNet New York = SNY,
        TNT, TBS, USA Network = USA Network East = USA Net, truTV, FX, FXX, AMC, A&E = A and E, Bravo, E! = E! Entertainment, Syfy = SyfyHD, Freeform,
        Paramount Network = Paramount, Comedy Central = Comedy Central East, MTV, MTV2, VH1, BET, CMT, TV Land, WE tv, IFC,
        SundanceTV = Sundance, Lifetime, Hallmark Channel = Hallmark, OWN, Oxygen = Oxygen True Crime, BBC America, Pop,
        Discovery = Discovery Channel = Discovery Channel East, History, National Geographic = Nat Geo, Nat Geo Wild,
        Animal Planet, TLC, Investigation Discovery = ID, HGTV, Food Network, Travel Channel, Science = Discovery Science,
        HBO = HBO East, HBO 2, HBO Signature, HBO Comedy, HBO Family, HBO Zone, Showtime = Showtime East, Starz = Starz East,
        Cinemax = Cinemax East, MGM+, TCM, FX Movie Channel = FXM,
        CNN, FOX News = FOX News Channel, MS NOW = MSNBC, CNBC, FOX Business = FOX Business Network, Bloomberg = Bloomberg TV,
        HLN, C-SPAN = CSPAN, The Weather Channel = Weather Channel,
        Disney Channel, Disney Junior = Disney Jr East, Disney XD, Nickelodeon = Nickelodeon East, Nick Jr. = Nick Jr,
        Cartoon Network = Cartoon Network East, Adult Swim, Boomerang, PBS Kids
        """,
    "be" to """
        La Une, Tipik, La Trois, RTL TVI = RTL-TVI, RTL Club = Club RTL, RTL Plug = Plug RTL, AB3, ABXplore, LN24,
        VRT 1 = Een, VRT Canvas = Canvas, VTM, Play = Play 4, VTM 2, VTM 3, VTM 4
        """,
    "ch" to "RTS 1 = RTS Un, RTS 2 = RTS Deux, SRF 1, SRF zwei = SRF 2, RSI La 1, RSI La 2, 3+, 4+, 5+, 6+",
    "es" to """
        La 1, La 2, Antena 3, Cuatro, Telecinco, laSexta = La Sexta, Teledeporte, GOL PLAY = Gol,
        M+ LaLiga TV = M+ LaLiga = Movistar LaLiga, DAZN LaLiga, LaLiga TV Hypermotion = LaLiga Hypermotion,
        Movistar Liga de Campeones = M+ Liga de Campeones, Movistar Deportes 1 = Movistar Deportes = M+ Deportes = M+ Deportes 1,
        Movistar Deportes 2 = M+ Deportes 2, Movistar Deportes 3 = M+ Deportes 3, Movistar Golf = M+ Golf,
        Vamos = #Vamos = M+ Vamos = Movistar Vamos, Movistar Plus+ = Movistar Plus = M+, DAZN 1, DAZN 2, DAZN 3, DAZN 4, DAZN F1,
        Eurosport 1, Eurosport 2
        """,
    "it" to "Rai 1, Rai 2, Rai 3, Rete 4, Canale 5, Italia 1, La7, TV8, Nove, Rai 4",
    "de" to "Das Erste = ARD, ZDF, RTL, Sat.1, ProSieben = Pro7, VOX, Kabel Eins, RTLZWEI = RTL 2, 3sat, Arte",
    "pt" to """
        RTP 1, RTP 2, SIC, TVI, SIC Notícias, RTP Notícias = RTP 3, CNN Portugal, CMTV = CM TV, Canal 11,
        Sport TV+, Sport TV 1, Sport TV 2, Sport TV 3, Sport TV 4, Sport TV 5, Sport TV 6, Sport TV 7,
        DAZN 1 = Eleven Sports 1, DAZN 2 = Eleven Sports 2, DAZN 3 = Eleven Sports 3, DAZN 4 = Eleven Sports 4, DAZN 5 = Eleven Sports 5,
        Benfica TV = BTV = BTV1, Sporting TV, Porto Canal
        """,
    "nl" to "NPO 1, NPO 2, NPO 3, RTL 4, RTL 5, SBS 6, RTL 7, Veronica = Veronica / Disney Jr, Net 5, RTL 8, SBS 9, RTL Z, ESPN 1 = ESPN, ESPN 2, ESPN 3, ESPN 4",
    "pl" to "TVP 1, TVP 2, Polsat, TVN, TV4, Polsat Sport 1 = Polsat Sport",
    "tr" to "TRT 1, Kanal D, Show TV, Star TV, ATV, NOW = NOW TV = FOX TV, TV8, beIN Sports 1 = beIN Sports = Beinsports, beIN Sports 2, beIN Sports 3, beIN Sports 4",
    // The networks run one station per city: Toronto's in English, Montreal's in French.
    "ca" to """
        CBC = CBC Toronto = CBLT, CTV = CTV Toronto, Global = Global Toronto, Citytv = Citytv Toronto,
        ICI Radio-Canada Télé = Radio-Canada = ICI Télé = CBFT Montréal = CBFT-DT, TVA = TVA Montréal = CFTM Montréal,
        Noovo, Télé-Québec, TSN 1, TSN 2, TSN 3, TSN 4, TSN 5, RDS, RDS 2, TVA Sports, TVA Sports 2
        """,
    "br" to "Globo = TV Globo = Rede Globo = Globo SP, SBT, Record = Record TV, Band, RedeTV!, SporTV, SporTV 2, SporTV 3, Premiere = Premiere Clubes",
    "mx" to """
        Las Estrellas = Canal 2 = Canal de las Estrellas, Azteca Uno = Azteca 1, Azteca 7 = Azteca 7 (XHLAT) Nuevo Laredo MX, Canal 5,
        Canal Once = Canal 11, TUDN, ESPN = ESPN MX, ESPN 2, ESPN 3
        """,
    "ar" to "Telefe, El Trece = Canal 13, América TV = América, El Nueve = Canal 9, TV Pública = Televisión Pública = Canal 7, TyC Sports, ESPN, ESPN 2, ESPN 3",
    "ae" to "Dubai TV = Dubai, Abu Dhabi TV = Abu Dhabi, Sharjah TV = Sharjah",
    "in" to "Sony TV = Sony Entertainment Television = SET = SET SD, Sony SAB, Star Plus, Zee TV, Colors",
    // Each city has its own.
    "au" to "ABC = ABC Sydney = ABCSydney, SBS, Channel 7 = 7 = Seven = 7Sydney, Channel 9 = 9 = Nine = 9Sydney, Channel 10 = 10 = Ten = 10Sydney",
        )
    }
}

/** One station of a country, whatever number of copies the lists hold: best picture first, never empty. */
class Station(val name: String, val copies: List<Channel>, val logo: String?) {
    /** The copy to watch, under the station's own name. */
    val channel: Channel = copies[0].shownAs(name, logo, copies.filter { it.archive != null }.maxByOrNull { it.archive!!.days })
}

/** [code] is null for the channels whose country nothing tells. */
class Country(val code: String?, val stations: List<Station>) {
    val key get() = code.orEmpty()
    fun name(locale: Locale): String? = code?.let { Locale("", it.uppercase(Locale.ROOT)).getDisplayCountry(locale) }
    /** Two letters of their own draw a flag. */
    val flag: String? get() = code?.uppercase(Locale.ROOT)?.map { String(Character.toChars(0x1F1E6 + (it - 'A'))) }?.joinToString("")
}

/** Every channel by country, each station once, in the order its viewers know. */
class CountryLineup(channels: List<Channel>, home: List<String> = homeCountries(), locale: Locale = Locale.getDefault()) {
    val countries: List<Country>

    init {
        val first = home + POPULAR
        // Tens of thousands of channels sit in a few hundred folders.
        val folders = HashMap<String, String?>()
        val drafts = LinkedHashMap<String?, Draft>()
        for (channel in channels) if (isStation(channel)) {
            val filed = channel.group?.let { folders.getOrPut(it) { ChannelName.countryOfFolder(it) } }
            val country = ChannelName.countryOf(channel, filed)
            drafts.getOrPut(country) { Draft(country) }.add(channel)
        }
        val compare = Collator.getInstance(locale)
        countries = drafts.map { (code, draft) -> Country(code, draft.stations()) }.sortedWith { a, b ->
            fun rank(c: Country) = if (c.code == null) Int.MAX_VALUE else first.indexOf(c.code).let { if (it < 0) first.size else it }
            rank(a).compareTo(rank(b)).takeIf { it != 0 } ?: compare.compare(a.name(locale).orEmpty(), b.name(locale).orEmpty())
        }
    }

    /** The channels of a country, as its page shows them. */
    fun channels(code: String): List<Channel> = countries.firstOrNull { it.key == code }?.stations?.map { it.channel }.orEmpty()

    private class Draft(country: String?) {
        private class Found(val name: String, val rank: Int) { val copies = ArrayList<Pair<Channel, Int>>(2) }
        private val order = CountryOrder.of(country)
        private val found = LinkedHashMap<String, Found>()

        fun add(channel: Channel) {
            val title = ChannelName.title(channel.provided)
            val station = ChannelName(title).station.ifEmpty { return }
            val place = order.place(station)
            // Two names of one place are one station.
            found.getOrPut(place?.let { "#${it.rank}" } ?: station) { Found(place?.name ?: title, place?.rank ?: Int.MAX_VALUE) }
                .copies += channel to (ChannelName(channel.provided).quality?.ordinal ?: -1)
        }

        fun stations(): List<Station> {
            // A panel gives a whole folder one picture, "4K" for one: the more stations share it, the less it is a logo.
            val sharing = HashMap<String, Int>()
            for (f in found.values) f.copies.mapNotNullTo(HashSet()) { it.first.logo }.forEach { sharing.merge(it, 1, Int::plus) }
            return found.values.sortedBy { it.rank }.map { f ->
                val best = f.copies.sortedByDescending { it.second }.map { it.first }
                val logos = best.mapNotNull { it.logo }.groupingBy { it }.eachCount()
                Station(best.firstOrNull { it.isRenamed }?.name ?: f.name, best, logos.keys.minWithOrNull(compareBy({ sharing[it] ?: 1 }, { -(logos[it] ?: 0) }, { it })))
            }
        }
    }

    companion object {
        /** What most viewers look for besides their own. */
        private val POPULAR = listOf("gb", "us")

        /** The device's region, then the one its language comes from: "fr" is France. */
        fun homeCountries(locale: Locale = Locale.getDefault()): List<String> {
            val spoken = when (val language = locale.language) { "en" -> "us"; "pt" -> "br"; "ar" -> "eg"; else -> language.takeIf { it.uppercase(Locale.ROOT) in Locale.getISOCountries() } }
            return listOfNotNull(locale.country.lowercase(Locale.ROOT).ifEmpty { null }, spoken).distinct()
        }

        /** One-off events and round-the-clock reruns are no stations. */
        internal fun isStation(channel: Channel) = "##" !in channel.provided && listOf(channel.provided, channel.group.orEmpty()).none { "PPV" in it || "24/7" in it || "REPLAY" in it }
    }
}
