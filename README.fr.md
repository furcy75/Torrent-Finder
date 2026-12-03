<div align="center">

<img src="assets/icon/app_icon.png" alt="Torrent To Seedr Logo" width="128" height="128" />

# Torrent To Seedr

**Moteur de recherche Torrent autonome (tout le catalogue) avec extracteur de sites personnalisés, bac à sable anti-virus et intégration Seedr.cc multi-comptes**

*100 % autonome sur Android, Windows et Linux — Zéro serveur, zéro publicité, zéro navigateur piégé, interface en 30 langues.*

[🇬🇧 English](README.md) | **🇫🇷 Français** | [🇪🇸 Español](README.es.md) | [🇩🇪 Deutsch](README.de.md) | [🇳🇱 Nederlands](README.nl.md) | [🇮🇹 Italiano](README.it.md)

[![Build & Release](https://github.com/furcy75/Torrent-Finder/actions/workflows/build-release.yml/badge.svg)](https://github.com/furcy75/Torrent-Finder/actions/workflows/build-release.yml)
[![Latest Release](https://img.shields.io/github/v/release/furcy75/Torrent-Finder?color=22c55e&label=Version)](https://github.com/furcy75/Torrent-Finder/releases/latest)
[![Téléchargements](https://img.shields.io/github/downloads/furcy75/Torrent-Finder/total?color=6366f1&label=T%C3%A9l%C3%A9chargements)](https://github.com/furcy75/Torrent-Finder/releases)
[![Platforms](https://img.shields.io/badge/Plateformes-Android%20%7C%20Windows%20%7C%20Linux-38bdf8)](#téléchargement)
[![GitHub Sponsors](https://img.shields.io/badge/Soutenir-GitHub%20Sponsors-db2777?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/furcy75)
[![License: MIT](https://img.shields.io/badge/Licence-MIT-94a3b8.svg)](LICENSE)

</div>

---

## 🎯 Pourquoi Torrent To Seedr ?

Chercher un fichier `.torrent` sur le web expose habituellement à deux menaces majeures : les **pages web publicitaires piégées** (popups, faux boutons « Download », scripts malveillants) et les **faux torrents** contenant des exécutables déguisés (`Film.mkv.exe`, raccourcis `.lnk`, archives `.rar` piégées).

**Torrent To Seedr** élimine ces deux risques grâce à une architecture **100 % locale et autonome** :

- **Aucun serveur requis** : l'APK Android tourne en totale autonomie sur votre téléphone, tout comme l'application Windows et Linux.
- **Aucune WebView / aucun navigateur** : les recherches s'effectuent exclusivement via des requêtes HTTP brutes (APIs JSON / RSS XML / métadonnées).
- **Bac à sable intégré** : chaque `.torrent` est téléchargé en mémoire dans un **Isolate Dart séparé**, inspecté fichier par fichier, puis **reconstruit à neuf** sans métadonnées externes avant d'être enregistré ou envoyé vers Seedr.
- **Interface multilingue (30 langues)** : changez instantanément parmi **30 langues** (English, Français, Español, Deutsch, Nederlands, Italiano, Português, Русский, Polski, Türkçe, Українська, Română, Čeština, Slovenčina, Magyar, Svenska, Norsk, Dansk, Suomi, Ελληνικά, Български, Hrvatski, Српски, العربية, עברית, 中文, 日本語, 한국어, हिन्दी, Bahasa Indonesia — dont le mode RTL) via le drapeau situé à côté des paramètres.

---

## 📦 Téléchargement

Récupérez directement la dernière version prête à l'emploi depuis [**GitHub Releases**](https://github.com/furcy75/Torrent-Finder/releases/latest) :

| Plateforme | Fichier | Installation |
| :--- | :--- | :--- |
| **Android** *(autonome)* | [`TorrentToSeedr-Android.apk`](https://github.com/furcy75/Torrent-Finder/releases/latest/download/TorrentToSeedr-Android.apk) | Installer l'APK directement sur le téléphone |
| **Windows** *(Installateur)* | [`TorrentToSeedr-Windows-Setup.exe`](https://github.com/furcy75/Torrent-Finder/releases/latest/download/TorrentToSeedr-Windows-Setup.exe) | Double-clic (DLLs Visual C++ incluses, zéro prérequis) |
| **Windows** *(Portable)* | [`TorrentToSeedr-Windows-Portable.zip`](https://github.com/furcy75/Torrent-Finder/releases/latest/download/TorrentToSeedr-Windows-Portable.zip) | Décompresser et lancer `safetorrent.exe` |
| **Linux** *(Ubuntu / Debian / Mint)* | [`TorrentToSeedr-Linux-amd64.deb`](https://github.com/furcy75/Torrent-Finder/releases/latest/download/TorrentToSeedr-Linux-amd64.deb) | `sudo apt install ./TorrentToSeedr-Linux-amd64.deb` |
| **Linux** *(Portable)* | [`TorrentToSeedr-Linux-x64.tar.gz`](https://github.com/furcy75/Torrent-Finder/releases/latest/download/TorrentToSeedr-Linux-x64.tar.gz) | Décompresser et lancer `./safetorrent` |

---

## ✨ Fonctionnalités principales

- **Recherche d'informations & Recherche Torrent séparées** : recherchez d'abord la fiche Film/Série (optionnel — AlloCiné, Wikidata, TVMaze, IMDb), cliquez sur un titre dans la langue souhaitée pour remplir le champ **Recherche Torrent**, puis modifiez librement votre requête avant de lancer la recherche.
- **Filtres rapides mémorisés, tri par défaut, drapeaux & Visionneuse NFO** : choisissez votre **tri par défaut** dans ⚙️ Paramètres (`Seeders`, `Date ↓`, `Date ↑`, `Qualité`, `Taille`), tous vos filtres cliqués restent enregistrés automatiquement (`Seeders actifs`, `≥ 10 seeders`, `< 1 / 2 / 5 Go`, `4K / 1080p / 720p / 480p SD`, `HDTV / DVDRip / WEBRip / HDRip`, `H.264 / x265 / AV1`, `MULTI / FRENCH / VO / ENGLISH`, `Sans CAM/TS`), drapeaux vectoriels dans les résultats et NFO texte brut sécurisé.
- **Vignettes visuelles sur les résultats & fichiers `.torrent` locaux** : affichage automatique d'une affiche / pochette cliquable sur les résultats pour vérifier au premier coup d'œil qu'il s'agit du bon titre, et bouton **Ouvrir `.torrent`** (ou *Ouvrir avec* sur PC) pour inspecter un fichier `.torrent` local dans le Bac à Sable et l'envoyer sur Seedr.
- **Intégration Seedr.cc (Aperçu vidéo, Wishlist Seedr, multi-comptes)** : connexion par **Email & Mot de passe** (compatible **remplissage automatique Bitwarden sur Android**, seul le jeton OAuth est conservé localement), **aperçu vidéo en streaming direct** dans VLC / mpv / lecteur système (0 Mo supplémentaire), **gestion directe de la Wishlist Seedr** (lancer un téléchargement ou supprimer un élément), sélecteur manuel de compte avec **quota libre + indicateur de téléchargement en cours**, et **notification discrète de 2 s « Fichier téléchargé »**.
- **11 sources intégrées (tout le catalogue) + Flux RSS par mot-clé** : Knaben, APIBay (NFO), TorrentCSV, YTS (multi-miroirs), EZTV, BitSearch, Nyaa, SubsPlease, SolidTorrents, LimeTorrents, Internet Archive — recherche complète sans restriction (films, séries, animés, musique, livres, logiciels, jeux…) avec **tri par date**, plus **📡 Flux RSS par mot-clé (`feed/?s={query_plus}`)** dans ⚙️ Paramètres avec **presets cliquables** et **test multi-formats en parallèle** (détection et validation en un clic de `/feed/?s={query_plus}`, `/?feed=rss2&s={query_plus}`, `/rss?q={query_plus}`, etc., extraction automatique des liens `magnet:` / `.torrent` dans le flux ou sur la fiche d'article, Import/Export JSON).

---

## 💖 Soutenir le projet

**Torrent To Seedr** est gratuit, open-source et sans publicité. Vous pouvez soutenir son développement via [**GitHub Sponsors**](https://github.com/sponsors/furcy75).

[![Sponsoriser sur GitHub](https://img.shields.io/badge/Faire%20un%20don-GitHub%20Sponsors-db2777?style=for-the-badge&logo=githubsponsors&logoColor=white)](https://github.com/sponsors/furcy75)

---

## ⚖️ Avertissement légal & Licence

Torrent To Seedr est un outil technique de recherche et d'assainissement de métadonnées BitTorrent (`.torrent`). L'application n'héberge aucun contenu protégé. Chaque utilisateur est seul responsable de l'usage qu'il en fait. Distribué sous licence **MIT** — voir [LICENSE](LICENSE).
