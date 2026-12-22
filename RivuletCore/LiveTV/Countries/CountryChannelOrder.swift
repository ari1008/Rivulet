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

    private let places: [String: Place]

    init(country: String?) { places = country.flatMap { Self.byCountry[$0] } ?? [:] }

    func place(of station: String) -> Place? { places[station] }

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
            BBC One = BBC 1, BBC Two = BBC 2, ITV1 = ITV, Channel 4, 5 = Channel 5, ITV2, BBC Three = BBC 3 / CBBC,
            BBC Four = BBC 4 / CBeebies, ITV3, Sky Mix, TLC, E4, Film4, Quest, More4, U&Dave = Dave, U&Drama = Drama,
            5USA, U&W, ITV4, U&Yesterday = Yesterday, ITV Quiz, E4 Extra, 5Star, Sky Arts, DMAX, Quest Red, Legend
            """,
        "be": """
            La Une, Tipik, La Trois, RTL TVI = RTL-TVI, RTL Club = Club RTL, RTL Plug = Plug RTL, AB3, ABXplore, LN24,
            VRT 1 = Een, VRT Canvas = Canvas, VTM, Play = Play 4, VTM 2, VTM 3, VTM 4
            """,
        "ch": "RTS 1 = RTS Un, RTS 2 = RTS Deux, SRF 1, SRF zwei = SRF 2, RSI La 1, RSI La 2, 3+, 4+, 5+, 6+",
        "es": "La 1, La 2, Antena 3, Cuatro, Telecinco, laSexta",
        "it": "Rai 1, Rai 2, Rai 3, Rete 4, Canale 5, Italia 1, La7, TV8, Nove, Rai 4",
        "de": "Das Erste = ARD, ZDF, RTL, Sat.1, ProSieben, VOX, Kabel Eins, RTLZWEI, 3sat, Arte",
        "pt": "RTP 1, RTP 2, SIC, TVI",
        "nl": "NPO 1, NPO 2, NPO 3, RTL 4, RTL 5, SBS 6, RTL 7, Veronica = Veronica / Disney Jr, Net 5, RTL 8, SBS 9, RTL Z",
    ]
}
