# Cap Privacy Policy

_Last updated: 22 November 2026_

Cap ("the app") is a video player. This policy explains what happens to your data.

## What stays on your device

- **Your videos and audio files.** Cap plays them locally. They are never uploaded.
- **Settings, recent files, resume positions and playlists.** These are stored only on your device.
- **API keys and passwords you enter for online services.** These are stored in your operating system's protected storage (Android Keystore, iOS Keychain or Windows data protection). They are excluded from cloud backups and device transfers.

Cap has no accounts, no analytics, no advertising and no tracking. The developer runs no servers and receives none of your data.

## Optional online features

Some features contact a third-party service. They run **only when you use them**, and only with the service you select in **Settings → Online services**.

| Feature | What is sent | To whom |
|---|---|---|
| Online subtitle search | The film title (and year, or the file's hash when "match exactly" is used), plus the language you choose | The subtitle service you select (for example OpenSubtitles, SubDL or Wyzie). Wikidata is used to look up the film's IMDb ID. |
| Live translation | The subtitle lines being translated | The translation service you select (for example MyMemory, LibreTranslate, Sarvam, Anthropic Claude, Google Gemini, Groq, OpenRouter or OpenAI) |
| Speech-to-text translation | Short audio extracts from the film being played | The speech-to-text service you select (for example Groq or OpenAI) |
| Your own API key | The key, sent only to the service it belongs to, over an encrypted connection (https) | That service |

Each service handles the data under its own privacy policy. Local or self-hosted services (such as Ollama or your own LibreTranslate) keep everything on your device or home network.

## Permissions

- **Local network (Join over Wi-Fi):** only while you turn on "Share over Wi-Fi". The film playing is sent directly to devices on your own Wi-Fi that enter the code shown. It never goes through the internet or the developer.
- **Internet:** only for the optional online features above and for streaming the web addresses you open.
- **Videos and music (media library):** if you allow it, Cap reads the list of videos and songs on your device to show them on its home page, like VLC. This list never leaves your device.
- **Files:** apart from the library, Cap reads only the files you pick or open with it.

**Incognito mode** (in the menu, Preferences, or when opening a network stream) stops Cap remembering what you play: no history, resume positions or reopening.

- **Camera (optional):** only to scan the QR code shown on another phone when you join it over Wi-Fi. No photo or video is taken or saved.

Cap does not use your location, contacts or microphone.

## Children

Cap is not directed at children under 13 and does not knowingly collect personal data from anyone.

## Deleting your data

In Cap, go to **Settings → Privacy → Forget all API keys**. Uninstalling the app removes all of its data from your device.

## Contact

Questions about this policy: **[your support e-mail]**
