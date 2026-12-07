# Publishing Cap on Google Play (testing first)

Do these steps in order. Steps 1–3 are on this PC; the rest are in the browser.

## 0. Decide before the first upload (cannot be changed later)

- **Package name.** It is `com.capplayer.app` (chosen 22 Nov 2026). After the first upload it is permanent.
- **Developer account type.** If your **personal** account was created after 13 Nov 2023, Google requires a **closed test with at least 12 testers who stay opted in for 14 days** before you can publish to everyone. Organisation accounts (which need a D-U-N-S number) skip this.

## 1. Create your upload key (once)

```powershell
powershell -ExecutionPolicy Bypass -File android\create-upload-key.ps1
```

- The script asks for a password and creates `%USERPROFILE%\.cap-keys\cap-upload.jks` and `android\key.properties`.
- **Back up both files and the password** (for example in a password manager). Never share them or commit them; `.gitignore` already excludes them.

## 2. Build the App Bundle

```powershell
flutter build appbundle --release --obfuscate --split-debug-info=build/debug-info
```

- Output: `build\app\outputs\bundle\release\app-release.aab`.
- Keep `build\debug-info` for each version you upload; you need it to read crash reports.
- For every new upload, raise the version in `pubspec.yaml`, for example `1.0.0+1` → `1.0.1+2`. The number after `+` must always go up.

## 3. Host the privacy policy

Play requires a public web link to a privacy policy. Publish `PRIVACY.md` on any free host, such as GitHub Pages, Google Sites or a Notion public page. Fill in your support e-mail first.

## 4. Play Console: create the app

1. Go to <https://play.google.com/console>. One-time developer fee: US$25.
2. **Create app** → name **Cap**, default language, **App**, **Free**, and accept the declarations.
3. Go to **Test and release → Testing → Internal testing → Create new release**.
   - Accept **Play App Signing** (recommended; Google keeps the final signing key).
   - Upload `app-release.aab`, add release notes, then **Save → Review release → Start rollout**.
4. Go to **Testers** → create an e-mail list (up to 100 people) → copy the **opt-in link** and send it to your testers. Internal testing is available within minutes, with no review.

## 5. Store listing and app content

These are required before closed or production testing.

### Main store listing

- **Short description** (max 80 characters): "Video player that plays one film to several Bluetooth headphones in sync."
- **Full description:**
  - VLC-style playback and shortcuts
  - Couple and group mode
  - Online subtitles
  - Live translation into Malayalam and 40+ other languages
- **Graphics:**
  - App icon, 512×512: use `assets/icon/cap_icon.png` resized.
  - Feature graphic, 1024×500.
  - At least 2 phone screenshots.

### App content

- **Privacy policy:** the link from step 3.
- **Ads:** No.
- **App access:** "All functionality is available without special access."
- **Content rating questionnaire:** a media player with no user-generated content of its own usually rates Everyone or PEGI 3. Answer honestly.
- **Target audience:** 13+ (or 18+). Not designed for children.
- **Data safety:**
  - Data collected by the developer: **None**.
  - Data shared with third parties: **Yes**, only when the user turns on an online feature:
    - "App activity → Other user-generated content" (subtitle lines sent for translation)
    - "Audio" (speech-to-text extracts)
    - Purpose: **App functionality**.
  - Encrypted in transit: **Yes**.
  - Users can request deletion: **Yes** (Settings → Privacy → Forget all API keys, or uninstall).
- **Government / financial / health apps:** No.
- **Foreground service (media playback)**: Play asks because Cap keeps playing and sharing over Wi-Fi with the screen off. Choose **Media playback** and describe: "Plays or shares the film the user started over Wi-Fi to their partner's phone, continuing when the screen is off." Play may ask for a short screen recording of that.
- **Photo and video permissions** (Play asks because Cap uses READ_MEDIA_VIDEO and READ_MEDIA_AUDIO): choose that the permissions are for the app's **core functionality**. Suggested text: "Cap is a video and music player. Its home page lists every video and song on the device so the user can browse and play them, like VLC. Media is only read locally to show and play it; nothing is uploaded." 

## 6. Closed testing, then production

1. **Closed testing → Create track**, upload the same AAB, and add at least 12 testers. Keep it running for 14 days.
2. When the requirement is met, open **Dashboard → Apply for production**. Answer the questions about your test, then roll out.

## iPhone / iPad (App Store)

You can't build or upload an iOS app from Windows. You need:

- an Apple Developer account (US$99 per year);
- a Mac with Xcode, or a cloud Mac build service such as Codemagic or GitHub Actions with a macOS runner.

The process is: build with `flutter build ipa`, upload through Transporter or Xcode, test with TestFlight, then submit for review (usually 1–3 days).
