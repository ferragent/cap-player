# Cap — Couple Audio Pair

**One movie. Two headphones.** Cap is a free, cross-platform media player in the
spirit of VLC, built for two people watching one screen: each partner gets their
own Bluetooth headphone with its own volume and latency, kept in sync.

Platforms: **Windows** and **Android** today, **iOS** from the same code (it needs a Mac to build).

## Download

Get the latest version from the [**Releases page**](../../releases/latest).

| Device | File | How to install |
|---|---|---|
| **Windows 10/11** (64-bit) | [Cap-Windows-x64.zip](../../releases/latest/download/Cap-Windows-x64.zip) | Unzip anywhere and run **Cap.exe**. Nothing to install. If SmartScreen warns, click *More info → Run anyway*. |
| **Android phones** (almost all, 2017+) | [Cap-Android-arm64.apk](../../releases/latest/download/Cap-Android-arm64.apk) | Open the file on the phone and allow *Install unknown apps* when asked. |
| Older 32-bit Android phones | [Cap-Android-armv7.apk](../../releases/latest/download/Cap-Android-armv7.apk) | Same as above. |
| Android emulators / Chromebooks (x86) | [Cap-Android-x86_64.apk](../../releases/latest/download/Cap-Android-x86_64.apk) | Same as above. |

Not sure which Android file? Use **arm64**. If it says "App not installed", try **armv7**.

### Downloaded or cloned Cap? Tell us what you think 💬

- **[Give feedback](../../issues/new?template=feedback.yml)**: about a minute.
- **[Report a problem](../../issues/new?template=bug.yml)**, or **[ask a question in Discussions](../../discussions)**.

## Support the developer

Cap is **free**, with no ads and no tracking, and it will stay that way. If it's useful to you, you can:

- **Pay what you want**: a Buy Me a Coffee link is coming soon.
- **Keep using it free**: a ⭐ star on this repository helps others find Cap.
- **Help out**: test new versions, translate, or send a pull request.

## Features

| Area | What CAP does |
|---|---|
| Playback engine | libmpv (via `media_kit`) plays nearly every format VLC plays: MKV, MP4, AVI, HEVC/H.265, AV1, VP9, AC3/E-AC3/DTS/TrueHD, FLAC, and streams such as HLS, DASH, RTSP and HTTP. |
| **Couple & group mode** (Windows) | Up to 8 headphones on one film. Each extra headphone gets its own audio-only engine; a sync loop keeps all of them within about 25 ms of the picture. Each one has its own volume and Bluetooth latency, remembered per headphone. "Add all" skips the low-quality Hands-Free (call) outputs, and "Restore last group" re-adds last time's headphones. |
| Couple & group mode (phones) | A guide to Samsung Dual Audio, Android LE Audio sharing / Auracast broadcast and iPhone Share Audio. |
| **Themes** | Telegram-style appearance: 8 colour themes plus a custom colour, Dark / Black (AMOLED) / Midnight backgrounds, and an app icon in any theme (Android launcher icon; Windows window and taskbar icon). |
| VLC-style options menu | **Left click** (configurable) or **right click** opens the full menu: Playback, Audio, Video, Subtitle, Media, Tools. On touch screens, use long-press. |
| VLC keyboard shortcuts | Space, F, arrows, `[` `]`, B/V, G/H, J/K, E, L, Ctrl+L playlist, Ctrl+I media info, Ctrl+T jump to time, Ctrl+F open folder, and more. Press **F1** for the full list. |
| Online subtitles | **Works out of the box with no key**: a free OpenSubtitles catalogue is built in. Add free keys for **OpenSubtitles.com, SubDL and Wyzie** to search those too. It uses the file hash for exact matches, looks up IMDb IDs for free through Wikidata, and you pick languages with one tap. |
| Translation (your choice of service) | **Y** shows a translated line on screen, Malayalam by default (46 languages available). Services: **MyMemory** (free, no key), **LibreTranslate** (free self-hosted), **Ollama** (free, offline), **Gemini / Groq / OpenRouter** (free tiers), **Sarvam AI** (Indian languages), **Claude**, **OpenAI**, or **any OpenAI-compatible API**. |
| Videos with no subtitles | On desktop, ffmpeg plus speech-to-text (Groq Whisper on its free tier, a local Whisper server, OpenAI, or a custom service), then translation. |
| VLC-like tools | Playlist, media information (codecs, bitrates, chapters), jump to time, open folder, drag & drop, chapters (PgUp/PgDn), always on top, snapshot, A-B repeat, sleep timer, loop. |
| Extras | Resume playback, night mode, dialogue boost, 10-band EQ, volume up to 200%, video EQ, aspect ratio, zoom, rotate, mobile gestures, every audio track inside the video file. |

### Free services at a glance

| Need | Free without signup | Free with a free key | Paid |
|---|---|---|---|
| Subtitles | OpenSubtitles catalogue (built in, no key) | OpenSubtitles (5/day, 20 with account) · SubDL · Wyzie (1,000 req/day) | |
| Translation | MyMemory (5k chars/day; 50k with e-mail) · Ollama (local) · LibreTranslate (self-hosted) | Gemini · Groq · OpenRouter `:free` · Sarvam credits | Claude · OpenAI |
| Speech-to-text | Local Whisper server | Groq Whisper | OpenAI |

Free quotas belong to each provider and can change; check their sites.

Audio: Cap plays only the audio tracks inside your video file (pick one with **B** or the tracks button). It does not download or generate audio.

## Library, resume and privacy (like VLC)

- **Home page library:** tabs for Video, Music, Folders and History.
  - Android: lists every video and song on the phone after the user allows media access. Thumbnails come from Android's media index.
  - Windows: scans Videos, Music, Downloads and Desktop. Add or remove folders on the Folders tab.
- **Reopen where you stopped:** when Cap starts, it reopens the last video, paused at the same spot. Pressing Stop cancels this. The setting is in Preferences → Playback.
- **Incognito:** Cap remembers nothing you play (no history, resume or reopen). Turn it on for one network stream in the stream dialog, or for everything in the home menu or Preferences.
- **Rotation lock (phones):** the player's top bar has a rotation button: rotate with phone, landscape or portrait. It is also in Preferences.

## Join over Wi-Fi (no extra hardware)

For phones that can't connect two Bluetooth headphones: each person uses their own phone or PC with Cap and their own headphones.

1. On the device playing the film: headphones button → **Share over Wi-Fi**. It shows a 4-digit code.
2. On the other phone: Cap home → Wi-Fi button → pick the device → enter the code.
3. The second phone plays the sound in sync. Switch on "Show the video here too" to mirror the picture as well.

How it works:
- The sharing device sends the film file over the local network, and the other phone plays it.
- Sync is corrected about three times a second with tiny speed changes. On one PC, two copies stayed within about 20 ms of each other.
- Only the film currently playing is shared, and only to devices that entered the code.
- Five wrong codes block that device for 2 minutes. Turning sharing off disconnects everyone.

Implemented in `lib/services/wifi_share.dart`, with tests in `test/wifi_share_test.dart`.

## Adding a new service

Every service is a small class in `lib/providers/`. Extend `SubtitleProvider`,
`TranslationProvider`, declare its `fields` (key, URL, model…),
and add it to the list in that file. The Online services screen builds its
settings UI from those fields automatically.

## Developing

```bash
flutter pub get
flutter run -d windows
flutter test --exclude-tags network   # unit tests
flutter test --tags network           # live checks of the free services
flutter build windows --release
flutter build apk --release
dart run flutter_launcher_icons       # after changing assets/icon/*
```

## Project layout

```
lib/
  core/        engine (couple-mode sync), shortcuts, settings, languages, subtitle parser
  providers/   subtitle, translation and speech-to-text services (pluggable)
  services/    live translator
  ui/          player, controls, VLC-style menu, dialogs, Online services screen
assets/icon/   app logo
```

## Subtitles: one at a time

Cap shows exactly one subtitle. Choosing a track (or Off) ends live translation. Turning translation on replaces the original line with the translated one.

## Security & privacy

- API keys are kept in the OS keystore (Android Keystore / iOS Keychain / Windows DPAPI), never in plain files, and are excluded from backups.
- User-entered service addresses must be https://. Plain http:// is allowed only for this computer or the home network.
- Downloads are size-limited and file names are sanitised.
- There is no analytics or tracking, and no developer servers. See [PRIVACY.md](PRIVACY.md); publishing steps are in [RELEASE.md](RELEASE.md).

## License

Cap is released under the [MIT License](LICENSE). Copyright © 2026 Flemin Paulson.
