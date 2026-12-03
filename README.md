<div align="center">

<img src="assets/icon/app_icon.png" alt="Torrent To Seedr Logo" width="128" height="128" />

# Torrent To Seedr

**Standalone Full-Catalog Torrent Search Engine with Custom Website Extractor, Anti-Malware Sandbox & Multi-Account Seedr.cc Integration**

*100% standalone on Android, Windows, and Linux — Zero server, zero ads, zero trapped browsers, 30-language UI.*

**🇬🇧 English** | [🇫🇷 Français](README.fr.md) | [🇪🇸 Español](README.es.md) | [🇩🇪 Deutsch](README.de.md) | [🇳🇱 Nederlands](README.nl.md) | [🇮🇹 Italiano](README.it.md)

[![Build & Release](https://github.com/furcy75/Torrent-Finder/actions/workflows/build-release.yml/badge.svg)](https://github.com/furcy75/Torrent-Finder/actions/workflows/build-release.yml)
[![Latest Release](https://img.shields.io/github/v/release/furcy75/Torrent-Finder?color=22c55e&label=Version)](https://github.com/furcy75/Torrent-Finder/releases/latest)
[![Total Downloads](https://img.shields.io/github/downloads/furcy75/Torrent-Finder/total?color=6366f1&label=Downloads)](https://github.com/furcy75/Torrent-Finder/releases)
[![Platforms](https://img.shields.io/badge/Platforms-Android%20%7C%20Windows%20%7C%20Linux-38bdf8)](#download)
[![GitHub Sponsors](https://img.shields.io/badge/Support-GitHub%20Sponsors-db2777?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/furcy75)
[![License: MIT](https://img.shields.io/badge/License-MIT-94a3b8.svg)](LICENSE)

</div>

---

## 🎯 Why Torrent To Seedr?

Searching for `.torrent` files on the web typically exposes users to two major risks: **malicious ad-filled web pages** (popups, fake "Download" buttons, drive-by scripts) and **fake torrents** hiding executables (`Movie.mkv.exe`, `.lnk` shortcuts, password-protected `.rar` traps).

**Torrent To Seedr** eliminates both threats with a **100% local, standalone architecture**:

- **No server required**: the Android APK runs completely solo on your phone, just like the Windows and Linux apps.
- **No WebView / no browser engine**: searches use raw HTTP requests only (JSON APIs / RSS XML / metadata).
- **Built-in Anti-Malware Sandbox**: every `.torrent` file is downloaded in memory inside an **isolated Dart Isolate**, inspected file-by-file, and **rebuilt cleanly** without external metadata before saving or sending to Seedr.
- **Instant 30-Language UI**: switch live between **30 languages** (English, Français, Español, Deutsch, Nederlands, Italiano, Português, Русский, Polski, Türkçe, Українська, Română, Čeština, Slovenčina, Magyar, Svenska, Norsk, Dansk, Suomi, Ελληνικά, Български, Hrvatski, Српски, العربية, עברית, 中文, 日本語, 한국어, हिन्दी, Bahasa Indonesia — including RTL) via the flag icon next to Settings.

---

## 📦 Download

Grab the latest ready-to-use binaries from [**GitHub Releases**](https://github.com/furcy75/Torrent-Finder/releases/latest):

| Platform | File | Installation |
| :--- | :--- | :--- |
| **Android** *(standalone)* | [`TorrentToSeedr-Android.apk`](https://github.com/furcy75/Torrent-Finder/releases/latest/download/TorrentToSeedr-Android.apk) | Install the APK directly on your device |
| **Windows** *(Installer)* | [`TorrentToSeedr-Windows-Setup.exe`](https://github.com/furcy75/Torrent-Finder/releases/latest/download/TorrentToSeedr-Windows-Setup.exe) | Double-click (Visual C++ DLLs bundled, zero prerequisites) |
| **Windows** *(Portable)* | [`TorrentToSeedr-Windows-Portable.zip`](https://github.com/furcy75/Torrent-Finder/releases/latest/download/TorrentToSeedr-Windows-Portable.zip) | Extract and launch `safetorrent.exe` |
| **Linux** *(Ubuntu / Debian / Mint)* | [`TorrentToSeedr-Linux-amd64.deb`](https://github.com/furcy75/Torrent-Finder/releases/latest/download/TorrentToSeedr-Linux-amd64.deb) | `sudo apt install ./TorrentToSeedr-Linux-amd64.deb` |
| **Linux** *(Portable)* | [`TorrentToSeedr-Linux-x64.tar.gz`](https://github.com/furcy75/Torrent-Finder/releases/latest/download/TorrentToSeedr-Linux-x64.tar.gz) | Extract and run `./safetorrent` |

---

## ✨ Key Features

### 🎬 Separate Info Lookup & Editable Torrent Search
1. **Movie / TV Series Info Lookup *(optional)***: look up a title on **AlloCiné**, **Wikidata**, **TVMaze**, and **IMDb** to view its **poster**, localized titles with **vector country flags**, and TV series season release dates — or click **Skip this step**.
2. **Editable Torrent Search**: click any localized title (or season tag) to populate the **Torrent Search** box, then freely edit or append extra keywords (`FRENCH`, `1080p`, `S02E01`, year...) before running the search.
3. **One-Click Reset** to start a fresh search from scratch.

### 🏷️ Persistent Quick Filters, Default Sort & Secure NFO Viewer
- **Saved filters & default sort**: every filter you toggle is automatically persisted in your settings (kept across searches and restarts), and you can pick your **Default Sort** (`Seeders`, `Date ↓`, `Date ↑`, `Quality`, `Size ↓`, `Size ↑`) in **⚙️ Settings**.
- **Row-grouped quick filters** *(all visible directly, no hidden menu)*:
  - **Availability**: `▲ Active seeders`, `🔥 ≥ 10 seeders`
  - **Max size**: `< 1 GB`, `< 2 GB`, `< 5 GB`
  - **Resolution**: `4K`, `1080p`, `720p`, `480p / SD`
  - **Source & Codec**: `HDTV`, `DVDRip`, `WEBRip`, `HDRip`, `H.264 / x264`, `x265`, `AV1`
  - **Version / Lang**: `MULTI`, `FRENCH`, `VO`, `ENGLISH`
  - **Quality**: `🚫 Exclude CAM/TS` *(enabled by default)*
- **Result Cover Thumbnails & Local `.torrent` Support**: displays clickable posters/cover thumbnails on search results so you can visually verify the right title, and lets you open local `.torrent` files directly from your PC/phone (or via *Open with Torrent To Seedr*) through the Anti-Malware Sandbox before sending to Seedr.
- **Language Flags in Results**: whenever languages (`FR`, `EN`, `ES`, `DE`, `NL`, `IT`, `MULTI`...) are present in torrent metadata, crisp vector country flags are displayed directly on each result card.
- **Plain-text NFO / Details Viewer**: displays NFO/MediaInfo safely in monospace text with zero HTML/JS execution.

### ☁️ Live Seedr.cc Integration (Wishlist, Video Preview, Multi-Account & Discreet Alerts)
- **One or More Seedr Accounts**: sign in with **Email & Password** (compatible with Android Bitwarden Autofill; only the OAuth token is saved locally — passwords are never stored).
- **Seedr Wishlist Manager**: view your Seedr account's Wishlist live, start downloading any wishlisted item in one tap, or remove it cleanly.
- **Quota & Active Transfer Picker**: before sending a Magnet link or sanitized `.torrent` file, **Torrent To Seedr** checks each account's live free space and indicates whether a **download is currently in progress**, letting you **manually choose** which account to use.
- **Discreet 2-Second Download Notification**: displays a clean 2-second floating notification (**"File downloaded"**, no modal popup and zero file details) as soon as a Seedr transfer finishes.
- **Live Account Management & Instant Video Preview**: switch accounts, view storage quota, monitor active transfers, browse folders/files, stream **video previews directly in VLC / mpv / system player** (0 extra MB), open direct HTTPS downloads, download folder ZIPs, copy direct URLs, and delete items in one tap.

### 📌 Watchlist (No Cluttered History)
- No unnecessary search history is stored.
- Save unfound movies or upcoming TV series with their **poster**, multilingual titles, and **next season release date** (with a one-click date refresh button).

---

## 🛡️ Sandbox Architecture

```mermaid
flowchart LR
    U["Full-Catalog Search"] --> I["11 Raw HTTP Indexers + Custom Sites<br/>(JSON / RSS / HTML, zero JS)"]
    I --> R["Deduplicated Results<br/>+ Static Pre-Scan"]
    R --> W["Isolated Dart Isolate<br/>(2 MiB cap, Anti-SSRF)"]
    W --> B["Strict Bencode Decoder<br/>(Max depth 32)"]
    B --> S["Anti-Malware Inspector<br/>(Blocks .exe/.lnk/.bat/RTLO/../.rar)"]
    S -->|Threat detected| X["⛔ Blocked + Detailed Report"]
    S -->|100% Video/Subtitles| C["Clean .torrent Rebuilder<br/>(Bit-exact SHA-1 info_hash)"]
    C --> D["✅ Safe .torrent Export or Seedr Upload"]
```

---

## 🔎 11 Built-in Full-Catalog Indexers + Keyword RSS Feeds

All sources search the **entire catalog** (Movies, TV Series, Anime, Music, Books, Software, Games...) and can be toggled individually in **⚙️ Settings**:
- **11 Built-in Indexers**: **Knaben** (multi-tracker: 1337x, TPB, TGx, RuTracker, Nyaa...), **APIBay** (with full NFO), **TorrentCSV**, **YTS** (multi-mirror), **EZTV**, **BitSearch**, **Nyaa**, **SubsPlease**, **SolidTorrents**, **LimeTorrents**, **Internet Archive**.
- **📡 Keyword RSS Feeds (`feed/?s={query_plus}`)**: enter any website address (or an RSS URL directly) in **⚙️ Settings**, pick a clickable RSS format preset, or click **Test all formats** to probe `/feed/?s={query_plus}`, `/?feed=rss2&s={query_plus}`, `/rss?q={query_plus}`, and other common endpoints in parallel — pure HTTP, zero browser, zero ads, with **JSON Import / Export**.

---

## 💖 Support the Project

**Torrent To Seedr** is 100% free, open-source, and ad-free. If you enjoy using it, you can support ongoing development through [**GitHub Sponsors**](https://github.com/sponsors/furcy75) (also accessible via the dedicated donate icon inside the app).

[![Sponsor on GitHub](https://img.shields.io/badge/Donate-GitHub%20Sponsors-db2777?style=for-the-badge&logo=githubsponsors&logoColor=white)](https://github.com/sponsors/furcy75)

---

## 🛠️ Local Development & Build

Requirements: [Flutter 3.24+](https://docs.flutter.dev/get-started/install) (Dart 3.3+) and Python 3 + Pillow *(to generate platform icons)*.

```bash
git clone https://github.com/furcy75/Torrent-Finder.git
cd Torrent-Finder

flutter create --platforms=android,windows,linux --org com.safetorrent --project-name safetorrent .
python3 installer/generate_icons.py --platform android   # or windows / linux
flutter pub get

flutter analyze
flutter test -r expanded

flutter build apk --release        # Android APK
flutter build windows --release    # Windows x64
flutter build linux --release      # Linux x64
```

---

## ⚖️ Legal Notice & License

Torrent To Seedr is a technical tool for searching and sanitizing BitTorrent metadata (`.torrent`). The application hosts no copyrighted material. Users are solely responsible for how they use this software and for complying with applicable copyright laws in their jurisdiction.

Licensed under the **MIT License** — see [LICENSE](LICENSE).
