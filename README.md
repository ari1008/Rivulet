<div align="center">

<img src="RivuletMac/Assets.xcassets/AppIcon.appiconset/icon_256x256@1x.png" alt="Tribune" width="160">

# Tribune

**Films, séries, sport et TV en direct depuis tes propres serveurs, sur iPhone, iPad et Apple TV.**

</div>

> [!IMPORTANT]
> Tribune est une version modifiée et **non officielle** de [Rivulet](https://github.com/l984-451/Rivulet), l'app créée par **Bain Gurley**. L'essentiel de l'app vient de son travail et de celui des contributeurs de Rivulet. Tribune n'est ni faite, ni vérifiée, ni soutenue par eux : ne leur signale pas les problèmes de Tribune.
>
> Pour l'app d'origine : [Rivulet sur l'App Store](https://apps.apple.com/us/app/rivulet-for-plex/id6756892857).

*In English: Tribune is an unofficial, noncommercial fork of [Rivulet](https://github.com/l984-451/Rivulet) by Bain Gurley, under the same [PolyForm Noncommercial 1.0.0](LICENSE) license.*

## Ce qui vient de Rivulet

La lecture depuis Plex, Jellyfin et Emby, la TV en direct (Dispatcharr, Xtream Codes, listes M3U), le guide, la musique, les sous-titres, le HDR et l'interface. Le [README de Rivulet](https://github.com/l984-451/Rivulet#readme) détaille tout cela.

## Ce que Tribune ajoute

- **Emby Connect** : se connecter à Emby avec son compte Emby Connect.
- **Ether-Remix** : se connecter à un serveur [Ether-Remix](https://github.com/Remix-Media/Ether-Remix), par le compte Plex ou par son adresse.
- **TV en direct** : chaînes rangées par pays, listes de chaînes, replay quand le fournisseur garde les programmes, passage automatique à une autre version de la chaîne quand elle coupe.
- **Sport** : matchs du jour, page de chaque match, chaîne qui le diffuse, scores cachés si on le souhaite.
- **Alertes et enregistrements** sur iPhone et iPad.
- **Recherche et collections** : recherche sur l'appareil qui accepte les fautes de frappe, collections par genre, saga, personne, studio ou récompense.
- **Demandes** de films et de séries avec Seerr.
- **Suivi** avec Trakt et Simkl, idées avec MDBList, sur iPhone et iPad.
- **Téléchargements** : série entière ou épisode suivant, taille réduite avec Emby Premiere.
- **Envoi vers la télé** depuis l'iPhone et l'iPad, avec AirPlay ou Chromecast.
- **Français** complété, nouvelle icône et nouvelle animation d'ouverture.

### Ce qui reste à essayer pour de vrai

Tribune est un projet personnel en cours. Ces parties n'ont été essayées qu'en simulateur ou avec de faux serveurs :

- les écrans ajoutés sur Apple TV ;
- l'envoi vers une vraie télé, en AirPlay ou en Chromecast ;
- les téléchargements en taille réduite d'Emby.

## Installer Tribune

Chaque version d'essai a deux fichiers :

| Fichier | Appareils | Version minimale |
| --- | --- | --- |
| `Tribune-iPhone-iPad.ipa` | iPhone et iPad | iOS et iPadOS 26 |
| `Tribune-AppleTV.ipa` | Apple TV | tvOS 26 |

1. Télécharge le fichier de ton appareil dans [Releases](../../releases), sans compte GitHub.
2. Installe le fichier avec un outil de sideload, par exemple [Sideloadly](https://sideloadly.io) pour l'iPhone et l'iPad, ou [atvloadly](https://github.com/bitxeno/atvloadly#desktop-app-macos--windows) pour l'Apple TV (app pour Mac sous macOS 15 ou plus récent, et pour Windows). L'outil le signe avec un compte Apple. Ces outils ne sont pas faits par Apple : prends de préférence un compte à part, pas ton compte principal. S'il refuse l'identifiant de l'app, choisis-en un autre dans ses options.
3. Sur iPhone et iPad, active le mode développeur dans Réglages > Confidentialité et sécurité, puis redémarre.

L'app s'ouvre 7 jours avec un compte Apple gratuit, un an avec un compte développeur payant. Il faut ensuite la réinstaller.

Les fichiers ne contiennent ni compte, ni clé, ni mot de passe : chacun ajoute les siens dans l'app.

### Limites de ces fichiers

- Pas de synchronisation iCloud.
- La page Découvrir et les collections exactes par service de streaming demandent une clé TMDB, gratuite. Crée-la sur [themoviedb.org](https://www.themoviedb.org/settings/api), puis colle-la dans l'app : Compte > TMDB sur iPhone et iPad, Réglages > Serveurs > TMDB sur Apple TV. Elle reste dans le trousseau de l'appareil.
- Les widgets de l'écran d'accueil et la rangée du haut sur Apple TV peuvent rester vides.

## Fabriquer l'app

Il faut Xcode 27.2 ou plus récent.

```bash
cp RivuletCore/Config/Secrets.swift.template RivuletCore/Config/Secrets.swift
open Rivulet.xcodeproj
```

`Rivulet` est l'app Apple TV, `Rivulet iOS` celle de l'iPhone et de l'iPad. Pour signer avec ton équipe Apple, lance `Scripts/own-team.py`. Le code garde les noms de Rivulet, pour suivre facilement ses mises à jour. `CLAUDE.md` décrit l'architecture.

## Licence

Tribune garde la licence de Rivulet, [PolyForm Noncommercial 1.0.0](LICENSE) :

> Required Notice: Copyright (C) 2025-2026 Bain Gurley

Tu peux l'utiliser, la modifier et la partager sans but commercial. Il est interdit de la vendre ou de la mettre dans un produit payant, et cela vaut aussi pour toute version dérivée de Tribune.

Les composants tiers gardent leur licence : FFmpeg en LGPL-2.1+, libdovi en MIT. Voir [LICENSE](LICENSE).

## Remerciements

- [Rivulet](https://github.com/l984-451/Rivulet), de Bain Gurley, et ses contributeurs. Pour le soutenir : [Ko-fi](https://ko-fi.com/l984_451).
- [AetherEngine](https://github.com/superuser404notfound/AetherEngine), le moteur de lecture
- [FFmpeg](https://ffmpeg.org/), [libdovi](https://github.com/quietvoid/dovi_tool) et [libass](https://github.com/libass/libass)
- [Plex](https://plex.tv/), [Jellyfin](https://jellyfin.org/), [Emby](https://emby.media/) et [Dispatcharr](https://github.com/Dispatcharr/Dispatcharr)
- [TMDB](https://www.themoviedb.org/), pour les images et les fiches

Tribune n'est affiliée ni à Rivulet, ni à Plex, Inc., ni au projet Jellyfin, ni à Emby LLC, ni à TMDB.
