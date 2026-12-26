# Tribune pour Android

Une seule application pour les smartphones, les tablettes et Android TV, à partir d'Android 7.

- **Films et séries** depuis ton serveur Emby (4.8.11 ou plus récent), Jellyfin ou Plex : accueil, bibliothèques, recherche, fiches, lecture avec reprise, choix du son et des sous-titres.
- **Connexion** par l'adresse du serveur, Emby Connect, Quick Connect (Jellyfin) ou un code sur plex.tv, avec le choix de la personne et du serveur.
- **Plusieurs serveurs ensemble**, de n'importe quelle sorte : accueil, recherche, favoris et collections réunis, chaque bibliothèque au nom de son serveur, et sur la fiche d'un film les autres serveurs qui l'ont. Un serveur éteint n'empêche pas de voir les autres.
- **Musique** de ton serveur : artistes, albums, playlists, genres, file d'attente, paroles synchronisées, téléchargements, fondu entre les titres, et lecture qui continue écran éteint.
- **Photos** de ton serveur : dossiers, souvenirs, favoris, plein écran avec zoom, diaporama, et une carte des lieux avec Plex et Jellyfin.
- **Télé en direct** depuis un abonnement Xtream ou une liste M3U que tu as déjà, avec un guide où l'heure avance de gauche à droite. Une seule chaîne est ouverte à la fois, car beaucoup d'abonnements n'en permettent pas plus. Avec un abonnement à plusieurs connexions, jusqu'à quatre chaînes côte à côte.
- **Son lu partout** : Tribune apporte ses propres décodeurs (Dolby Digital, Dolby Digital Plus, TrueHD, DTS, MP2, ALAC) pour les appareils qui ne les ont pas.
- **Chaînes rangées par pays**, avec leurs copies réunies : si une chaîne coupe, une autre copie prend le relais. Listes personnelles, chaînes renommées, dossiers verrouillés par un code, choix des dossiers à lire, guides de secours.
- **Sport** : les matchs, scores et classements de 26 compétitions, avec les chaînes de ton guide qui les diffusent. Équipes suivies, scores masqués jusqu'à la fin du replay, score en notification, alerte dix minutes avant un match sur une chaîne en français ou en anglais.
- **Nouvelles saisons et suites** des titres de tes favoris, avec une alerte le jour de la sortie.
- **Replay** des chaînes dont le fournisseur garde les programmes : revoir depuis le début, garder une copie, ou rattraper un enregistrement coupé.
- **Films et séries de l'abonnement Xtream**, dans une catégorie à part de ton serveur : dossiers, tris, reprise, favoris et recherche. Ce qui a été vu reste sur l'appareil. On peut tout masquer dans Compte.
- **Téléchargements** des films et des épisodes sur le téléphone et la tablette, avec pause et reprise. Ceux de l'abonnement laissent la place à ce que tu regardes.
- **Sous-titres en ligne** (Subvault, SubDL, SubSource, OpenSubtitles.com) avec tes propres comptes, ou pris dans un fichier, et décalage réglable.
- **Enregistrement** d'une chaîne, une fois ou chaque semaine : sur l'appareil, même écran éteint ou application fermée, ou sur ton propre [Dispatcharr](https://github.com/Dispatcharr/Dispatcharr), qui enregistre avec l'appareil éteint. On peut regarder la chaîne pendant qu'elle s'enregistre, avec une seule connexion ouverte.
- **Collections, recherche instantanée et « Ce soir »** : sagas, recherche qui pardonne les fautes de frappe, idées selon le temps que tu as, notes de Rotten Tomatoes, IMDb et autres avec tes propres clés gratuites.
- **Demandes** à ton Jellyseerr ou Overseerr, sans quitter l'application.
- **Trakt, Simkl et Letterboxd** : ce que tu regardes, tes étoiles et tes « j'aime ».
- **Widgets** sur le téléphone et la tablette (à regarder, ajouts récents, tes équipes) et rangée « Continuer à regarder » sur l'accueil d'Android TV.
- **Plusieurs personnes**, chacune avec ses équipes, ses chaînes favorites, ses listes, ses demandes et ses comptes de suivi, et si elle veut un code à quatre chiffres et son propre utilisateur sur le serveur. La première personne règle tout : les autres n'ont la télé en direct que si elle la leur donne, et peuvent ajouter leur propre abonnement.
- **Profils enfants** : seuls les films et séries classés pour leur âge, sans réglages, et un code pour en sortir.
- **Une seule ligne** : avant de lancer une chaîne, Tribune demande au fournisseur si quelqu'un d'autre regarde, plutôt que de le couper.
- **Gérer la maison**, pour qui administre un serveur Emby ou Jellyfin : qui regarde quoi, demandes à accepter, utilisateurs et limites de chacun.
- **D'un appareil à l'autre** : réglages et connexions copiés par le réseau de la maison, chiffrés, avec un code à comparer sur les deux écrans. Rien à taper sur la télé.
- **Chromecast** pour les films, les séries et les chaînes, depuis le téléphone et la tablette.
- **Image dans l'image** sur le téléphone et la tablette.
- **Contenus pornographiques masqués dès le départ**, dans les chaînes, les films, les séries et la recherche, derrière un code qui ne sert qu'à eux.

Tribune ne fournit aucun film, aucune chaîne et aucun abonnement.

## Construire

Il faut le SDK Android (plateforme 37.2) et un JDK 17 ou plus récent.

```bash
./gradlew assembleDebug
```

```bash
./gradlew testDebugUnitTest
```

Les décodeurs de son s'essaient sur un appareil branché :

```bash
./gradlew connectedDebugAndroidTest
```

## Tes identifiants

Ils restent sur l'appareil, chiffrés avec une clé du système. Aucun identifiant, aucune clé et aucune adresse de serveur ne se trouve dans ce dépôt, et l'application ne les écrit pas dans ses journaux.

La carte des photos demande à openstreetmap.org les morceaux de carte affichés à l'écran, et seulement quand on l'ouvre. Les photos et leurs positions ne lui sont pas envoyées, et les positions ne sont pas enregistrées sur l'appareil.

## Licence

Tribune est une application non officielle et non commerciale, tirée de [Rivulet](https://github.com/l984-451/Rivulet) de Bain Gurley, sous licence [PolyForm Noncommercial 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0) (voir `LICENSE`).

Required Notice: Copyright (C) 2025-2026 Bain Gurley

Bibliothèques : Jetpack Compose, Media3, OkHttp, Coil, kotlinx et les icônes Material de Google, sous licence Apache 2.0. Carte : © les contributeurs d'OpenStreetMap, sous licence ODbL.

Décodeurs de son : [FFmpeg](https://ffmpeg.org) 6.0.2, sous licence LGPL 2.1 (`native/sound/COPYING.LGPLv2.1`), sans aucune partie GPL, relié par le module FFmpeg de Media3 (Apache 2.0). `native/sound/build.sh` télécharge cette version exacte et refait les bibliothèques de `app/src/main/jniLibs` ; on peut y mettre son propre FFmpeg.
