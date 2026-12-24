// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// The order viewers of a country know their channels in: its broadcast numbering, or its main
/// networks where numbers vary. What a list leaves out keeps the provider's order, after it.
nonisolated struct CountryChannelOrder: Sendable {
    /// A station's place, and its name written properly.
    struct Place: Sendable {
        let rank: Int
        let name: String
    }

    private let country: String?
    private let places: [String: Place]

    init(country: String?) {
        self.country = country
        places = country.flatMap { Self.byCountry[$0] } ?? [:]
    }

    func place(of station: String) -> Place? { places[station] }

    /// The same for every name of one station. American networks run an eastern feed, the one meant
    /// when nothing is said, and a Pacific one three hours later.
    func key(of station: String) -> String {
        guard country == "us" else { return place(of: station).map { "#\($0.rank)" } ?? station }
        let bare = station.hasSuffix("east") && station != "east" ? String(station.dropLast(4)) : station
        let local = Self.localStation(bare)
        return (place(of: station) ?? place(of: bare) ?? local.flatMap(place(of:))).map { "#\($0.rank)" } ?? local ?? bare
    }

    /// Whether `station` is one of this country's, as far as its name alone tells.
    func has(_ station: String) -> Bool {
        place(of: station) != nil || (country == "us" && Self.localStation(station) != nil)
    }

    /// A network's station in one city, without its number: "fox5atlanta" and "foxnewsatlanta" are "foxatlanta".
    private static func localStation(_ station: String) -> String? {
        guard let match = station.wholeMatch(of: /(abc|cbs|nbc|fox)\d*(?:news)?([a-z]{4,})/) else { return nil }
        return String(match.1 + match.2)
    }

    /// The countries whose stations have a place.
    static let countries = Array(lists.keys)

    private static let byCountry = lists.mapValues { list in
        var places: [String: Place] = [:]
        for (rank, entry) in list.split(separator: ",").enumerated() {
            let names = entry.split(separator: "=").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            for name in names { places[ChannelName(name).station] = Place(rank: rank, name: names[0]) }
        }
        return places
    }

    /// Stations in order, each with the other names playlists give it after "=".
    private static let lists = [
        // The numbers in force since June 2025. Canal+ left them then: it keeps the fourth place it had for
        // forty years, and its other channels follow, with the sport ones first.
        "fr": """
            TF1, France 2, France 3, Canal+, France 4, France 5, M6, Arte, LCP = LCP 100% = LCP Public Sénat = Public Sénat,
            W9, TMC, TFX, Gulli, BFM TV = BFM, CNews, LCI, franceinfo = France Info TV, CStar, T18, NOVO19 = NOVO 19,
            TF1 Séries Films = TF1 Series, L'Équipe, 6ter, RMC Story, RMC Découverte, RMC Life, Chérie 25, Paris Première,
            Canal+ Sport, Canal+ Foot, Canal+ Sport 360, Canal+ Cinéma = Canal+ Cinéma(s), Canal+ Grand Écran,
            Canal+ Box Office, Canal+ Séries, Canal+ Docs, Canal+ Kids, beIN Sports 1, beIN Sports 2, beIN Sports 3,
            Ligue 1+, RMC Sport 1, RMC Sport 2, Eurosport 1, Eurosport 2, Infosport+
            """,
        "gb": """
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
        "us": """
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
        "be": """
            La Une, Tipik, La Trois, RTL TVI = RTL-TVI, RTL Club = Club RTL, RTL Plug = Plug RTL, AB3, ABXplore, LN24,
            VRT 1 = Een, VRT Canvas = Canvas, VTM, Play = Play 4, VTM 2, VTM 3, VTM 4
            """,
        "ch": "RTS 1 = RTS Un, RTS 2 = RTS Deux, SRF 1, SRF zwei = SRF 2, RSI La 1, RSI La 2, 3+, 4+, 5+, 6+",
        "es": """
            La 1, La 2, Antena 3, Cuatro, Telecinco, laSexta = La Sexta, Teledeporte, GOL PLAY = Gol,
            M+ LaLiga TV = M+ LaLiga = Movistar LaLiga, DAZN LaLiga, LaLiga TV Hypermotion = LaLiga Hypermotion,
            Movistar Liga de Campeones = M+ Liga de Campeones, Movistar Deportes 1 = Movistar Deportes = M+ Deportes = M+ Deportes 1,
            Movistar Deportes 2 = M+ Deportes 2, Movistar Deportes 3 = M+ Deportes 3, Movistar Golf = M+ Golf,
            Vamos = #Vamos = M+ Vamos = Movistar Vamos, Movistar Plus+ = Movistar Plus = M+, DAZN 1, DAZN 2, DAZN 3, DAZN 4, DAZN F1,
            Eurosport 1, Eurosport 2
            """,
        "it": "Rai 1, Rai 2, Rai 3, Rete 4, Canale 5, Italia 1, La7, TV8, Nove, Rai 4",
        "de": "Das Erste = ARD, ZDF, RTL, Sat.1, ProSieben = Pro7, VOX, Kabel Eins, RTLZWEI = RTL 2, 3sat, Arte",
        "pt": """
            RTP 1, RTP 2, SIC, TVI, SIC Notícias, RTP Notícias = RTP 3, CNN Portugal, CMTV = CM TV, Canal 11,
            Sport TV+, Sport TV 1, Sport TV 2, Sport TV 3, Sport TV 4, Sport TV 5, Sport TV 6, Sport TV 7,
            DAZN 1 = Eleven Sports 1, DAZN 2 = Eleven Sports 2, DAZN 3 = Eleven Sports 3, DAZN 4 = Eleven Sports 4, DAZN 5 = Eleven Sports 5,
            Benfica TV = BTV = BTV1, Sporting TV, Porto Canal
            """,
        "nl": "NPO 1, NPO 2, NPO 3, RTL 4, RTL 5, SBS 6, RTL 7, Veronica = Veronica / Disney Jr, Net 5, RTL 8, SBS 9, RTL Z, ESPN 1 = ESPN, ESPN 2, ESPN 3, ESPN 4",
        "pl": "TVP 1, TVP 2, Polsat, TVN, TV4, Polsat Sport 1 = Polsat Sport",
        "tr": "TRT 1, Kanal D, Show TV, Star TV, ATV, NOW = NOW TV = FOX TV, TV8, beIN Sports 1 = beIN Sports = Beinsports, beIN Sports 2, beIN Sports 3, beIN Sports 4",
        // The networks run one station per city: Toronto's in English, Montreal's in French.
        "ca": """
            CBC = CBC Toronto = CBLT, CTV = CTV Toronto, Global = Global Toronto, Citytv = Citytv Toronto,
            ICI Radio-Canada Télé = Radio-Canada = ICI Télé = CBFT Montréal = CBFT-DT, TVA = TVA Montréal = CFTM Montréal,
            Noovo, Télé-Québec, TSN 1, TSN 2, TSN 3, TSN 4, TSN 5, RDS, RDS 2, TVA Sports, TVA Sports 2
            """,
        "br": "Globo = TV Globo = Rede Globo = Globo SP, SBT, Record = Record TV, Band, RedeTV!, SporTV, SporTV 2, SporTV 3, Premiere = Premiere Clubes",
        "mx": """
            Las Estrellas = Canal 2 = Canal de las Estrellas, Azteca Uno = Azteca 1, Azteca 7 = Azteca 7 (XHLAT) Nuevo Laredo MX, Canal 5,
            Canal Once = Canal 11, TUDN, ESPN = ESPN MX, ESPN 2, ESPN 3
            """,
        "ar": "Telefe, El Trece = Canal 13, América TV = América, El Nueve = Canal 9, TV Pública = Televisión Pública = Canal 7, TyC Sports, ESPN, ESPN 2, ESPN 3",
        "ae": "Dubai TV = Dubai, Abu Dhabi TV = Abu Dhabi, Sharjah TV = Sharjah",
        "in": "Sony TV = Sony Entertainment Television = SET = SET SD, Sony SAB, Star Plus, Zee TV, Colors",
        // Each city has its own.
        "au": "ABC = ABC Sydney = ABCSydney, SBS, Channel 7 = 7 = Seven = 7Sydney, Channel 9 = 9 = Nine = 9Sydney, Channel 10 = 10 = Ten = 10Sydney",
    ]
}
