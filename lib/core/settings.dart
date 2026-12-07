import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where API keys and passwords are kept. The default uses the operating
/// system's protected store (Android Keystore, iOS Keychain, Windows DPAPI).
abstract class SecretStore {
  Future<Map<String, String>> readAll();
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class OsSecretStore implements SecretStore {
  static const _s = FlutterSecureStorage();
  @override
  Future<Map<String, String>> readAll() => _s.readAll();
  @override
  Future<void> write(String key, String value) => _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
}

/// In-memory store (tests, or if the OS store is unavailable).
class MemorySecretStore implements SecretStore {
  final Map<String, String> data = {};
  @override
  Future<Map<String, String>> readAll() async => Map.of(data);
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// Persistent user preferences for CAP.
///
/// Provider settings (URLs, models) are stored generically under
/// `p.<provider>.<field>` so new services can be added without touching this
/// class. Secrets (fields named `key` or `pass`) go to the OS-protected
/// [SecretStore] instead of the plain preferences file. Keys stay on the
/// device and are sent only to the service they belong to.
class CapSettings extends ChangeNotifier {
  CapSettings._(this._prefs, this._secretStore, this._secrets);

  final SharedPreferences _prefs;
  final SecretStore? _secretStore;
  final Map<String, String> _secrets;

  /// True when secrets are protected by the OS store.
  bool get secretsProtected => _secretStore is OsSecretStore;

  static bool isSecretKey(String key) => key.endsWith('.key') || key.endsWith('.pass');

  static Future<CapSettings> load({SecretStore? secrets}) async {
    final prefs = await SharedPreferences.getInstance();
    SecretStore? store = secrets ?? OsSecretStore();
    var values = <String, String>{};
    try {
      values = await store.readAll();
    } catch (e) {
      debugPrint('Secure storage unavailable: $e');
      store = null; // fall back to the preferences file
    }
    final s = CapSettings._(prefs, store, values);
    if (store != null) await s._migrateSecrets();
    return s;
  }

  /// Moves keys saved by older versions out of the plain preferences file.
  Future<void> _migrateSecrets() async {
    for (final k in _prefs.getKeys().toList()) {
      if (!k.startsWith('p.') || !isSecretKey(k)) continue;
      final v = _prefs.getString(k);
      if (v != null && v.isNotEmpty) {
        try {
          await _secretStore!.write(k, v);
          _secrets[k] = v;
        } catch (_) {
          continue; // keep it where it is rather than lose it
        }
      }
      await _prefs.remove(k);
    }
  }

  /// Deletes every saved API key and password.
  Future<void> forgetAllSecrets() async {
    for (final k in _secrets.keys.toList()) {
      await _secretStore?.delete(k);
    }
    _secrets.clear();
    for (final k in _prefs.getKeys().where((k) => k.startsWith('p.') && isSecretKey(k)).toList()) {
      await _prefs.remove(k);
    }
    notifyListeners();
  }

  // --------------------------------------------------- generic provider store
  String get(String key, [String fallback = '']) {
    final k = 'p.$key';
    if (_secretStore != null && isSecretKey(k)) return _secrets[k] ?? fallback;
    return _prefs.getString(k) ?? fallback;
  }

  void set(String key, String value) {
    final k = 'p.$key';
    value = value.trim();
    final store = _secretStore;
    if (store != null && isSecretKey(k)) {
      if (value.isEmpty) {
        _secrets.remove(k);
        store.delete(k);
      } else {
        _secrets[k] = value;
        store.write(k, value);
      }
      notifyListeners();
      return;
    }
    _setString(k, value);
  }

  bool flag(String key, [bool fallback = false]) =>
      _prefs.getBool('p.$key') ?? fallback;
  void setFlag(String key, bool v) => _setBool('p.$key', v);

  // ------------------------------------------------------- chosen services
  /// Active translation provider id (see providers/translation_providers.dart).
  String get translationProvider => get('translation.active', 'mymemory');
  set translationProvider(String v) => set('translation.active', v);


  /// Active speech-to-text preset id.
  String get sttProvider => get('stt.active', 'groq');
  set sttProvider(String v) => set('stt.active', v);

  /// Language that subtitle translation targets (ISO code). Malayalam default.
  String get targetLanguage => get('targetLanguage', 'ml');
  set targetLanguage(String v) => set('targetLanguage', v);

  /// Comma separated ISO codes for subtitle search, e.g. "en,ml".
  String get subtitleLanguages => get('subtitleLanguages', 'ml,en');
  set subtitleLanguages(String v) => set('subtitleLanguages', v);

  /// Path to ffmpeg (desktop only). Empty means "look on PATH".
  String get ffmpegPath => get('ffmpegPath');
  set ffmpegPath(String v) => set('ffmpegPath', v);

  // -------------------------------------------------------------- mouse
  /// What a single left click on the video does: "menu" (VLC-style options
  /// menu, the default), "playpause" or "none". Right click always opens the menu.
  String get leftClickAction => get('leftClick', 'menu');
  set leftClickAction(String v) => set('leftClick', v);

  // ------------------------------------------------------------ appearance
  /// Interface colour theme id (see `capPalettes`), or "custom".
  String get themeId => get('theme', 'cap');
  set themeId(String v) => set('theme', v);

  /// Hue (0-360) of the custom theme.
  double get customHue => _prefs.getDouble('customHue') ?? 330;
  set customHue(double v) => _setDouble('customHue', v);

  /// App-icon colour: "match" follows the interface theme.
  String get logoId => get('logo', 'match');
  set logoId(String v) => set('logo', v);

  String get background => get('background', 'dark');
  set background(String v) => set('background', v);

  // --------------------------------------------------------------- playback
  bool get resumePlayback => _prefs.getBool('resumePlayback') ?? true;
  set resumePlayback(bool v) => _setBool('resumePlayback', v);

  /// Reopen the video that was playing when the app was closed (like VLC).
  bool get reopenLast => _prefs.getBool('reopenLast') ?? true;
  set reopenLast(bool v) => _setBool('reopenLast', v);

  /// What was playing when the app was last closed (empty after Stop).
  List<String> get lastSession => _prefs.getStringList('lastSession') ?? const [];
  int get lastSessionIndex => _prefs.getInt('lastSessionIndex') ?? 0;
  void saveSession(List<String> uris, int index) {
    if (uris.isEmpty) {
      _prefs.remove('lastSession');
      _prefs.remove('lastSessionIndex');
    } else {
      _prefs.setStringList('lastSession', uris.take(500).toList());
      _prefs.setInt('lastSessionIndex', index);
    }
  }

  /// Incognito: nothing played is remembered (no Recent, resume or session).
  bool get incognito => _prefs.getBool('incognito') ?? false;
  set incognito(bool v) => _setBool('incognito', v);

  /// Wi-Fi listening: how far ahead this device plays (ms) to match the host.
  int get wifiLipSyncMs => _prefs.getInt('wifiLipSyncMs') ?? 0;
  set wifiLipSyncMs(int v) => _prefs.setInt('wifiLipSyncMs', v);

  /// Mobile screen rotation in the player: auto, landscape, portrait.
  String get orientation => _prefs.getString('orientation') ?? 'auto';
  set orientation(String v) => _setString('orientation', v);

  /// Volume ceiling in percent (VLC allows up to 200%).
  double get maxVolume => _prefs.getDouble('maxVolume') ?? 200;
  set maxVolume(double v) => _setDouble('maxVolume', v);

  List<String> get recentFiles =>
      _prefs.getStringList('recentFiles') ?? const <String>[];

  void addRecent(String uri) {
    final list = [uri, ...recentFiles.where((e) => e != uri)].take(20).toList();
    _prefs.setStringList('recentFiles', list);
    notifyListeners();
  }

  void clearRecent() {
    _prefs.remove('recentFiles');
    notifyListeners();
  }

  // Resume positions are kept in one JSON map: { uri: milliseconds }.
  Map<String, int> get _resumeMap {
    final raw = _prefs.getString('resumeMap');
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  Duration? resumePositionFor(String uri) {
    final ms = _resumeMap[uri];
    return ms == null ? null : Duration(milliseconds: ms);
  }

  void saveResumePosition(String uri, Duration? position) {
    final map = _resumeMap;
    if (position == null) {
      map.remove(uri);
    } else {
      map[uri] = position.inMilliseconds;
    }
    while (map.length > 300) {
      map.remove(map.keys.first);
    }
    _prefs.setString('resumeMap', jsonEncode(map));
  }

  // ------------------------------------------------- per-headphone memory
  // Bluetooth latency differs per headphone model, so it is remembered per
  // device: plug the same headphone in again and its delay comes back.
  Map<String, int> get _latencyMap {
    final raw = _prefs.getString('latencyMap');
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  int latencyFor(String deviceName, [int fallback = 0]) =>
      _latencyMap[deviceName] ?? fallback;

  void setLatencyFor(String deviceName, int ms) {
    if (deviceName == 'auto') return;
    final map = _latencyMap..[deviceName] = ms;
    _prefs.setString('latencyMap', jsonEncode(map));
  }

  /// Device names of the extra headphones in the last group (for "Restore").
  List<String> get lastGroup => _prefs.getStringList('lastGroup') ?? const [];
  set lastGroup(List<String> names) => _prefs.setStringList('lastGroup', names);

  /// Desktop media library folders (null = Videos, Music, Downloads, Desktop).
  List<String>? get libraryFolders => _prefs.getStringList('libraryFolders');
  set libraryFolders(List<String>? v) {
    v == null ? _prefs.remove('libraryFolders') : _prefs.setStringList('libraryFolders', v);
    notifyListeners();
  }

  /// Home page tab (0 video, 1 music, 2 folders) and sort order.
  int get libraryTab => _prefs.getInt('libraryTab') ?? 0;
  set libraryTab(int v) => _prefs.setInt('libraryTab', v);
  String get librarySort => _prefs.getString('librarySort') ?? 'date';
  set librarySort(String v) => _prefs.setString('librarySort', v);

  // ---------------------------------------------------------------- helpers
  void _setString(String k, String v) {
    _prefs.setString(k, v);
    notifyListeners();
  }

  void _setBool(String k, bool v) {
    _prefs.setBool(k, v);
    notifyListeners();
  }

  void _setDouble(String k, double v) {
    _prefs.setDouble(k, v);
    notifyListeners();
  }
}
