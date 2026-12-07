import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/settings.dart';

const libraryVideoExtensions = {
  'mp4', 'mkv', 'avi', 'mov', 'wmv', 'flv', 'webm', 'm4v', 'mpg', 'mpeg', 'ts',
  'm2ts', 'mts', '3gp', 'ogv', 'vob', 'divx', 'rm', 'rmvb', 'asf', 'f4v',
};
const libraryAudioExtensions = {
  'mp3', 'flac', 'wav', 'aac', 'm4a', 'ogg', 'opus', 'wma', 'ac3', 'dts', 'mka',
};

/// One video or song found on the device.
class MediaItem {
  const MediaItem({
    required this.path,
    required this.isAudio,
    this.size = 0,
    this.duration,
    this.modified,
    this.androidId,
    this.contentUri,
  });

  final String path;
  final bool isAudio;
  final int size;
  final Duration? duration;
  final DateTime? modified;

  /// Android MediaStore id and content:// address (used for thumbnails, and
  /// to play the file if its path can't be read directly).
  final int? androidId;
  final String? contentUri;

  String get name => p.basenameWithoutExtension(path);
  String get extension => p.extension(path).replaceFirst('.', '').toUpperCase();
  String get folderPath => p.dirname(path);
  String get folderName => p.basename(folderPath);

  /// What to hand to the player.
  String get playUri {
    if (contentUri != null && !File(path).existsSync()) return contentUri!;
    return path;
  }
}

enum LibrarySort { name, date, size }

/// Finds every video and song on the device, like VLC's Video/Audio tabs.
///
/// - Android: asks for the media permission and reads Android's media index
///   (MediaStore) through the `cap/media` channel in MainActivity.kt.
/// - Desktop: scans the library folders (Videos, Music, Downloads, Desktop by
///   default, plus any the user adds) in a background isolate.
class MediaLibrary extends ChangeNotifier {
  MediaLibrary(this.settings);

  final CapSettings settings;
  static const _channel = MethodChannel('cap/media');

  List<MediaItem> items = const [];
  bool scanning = false;
  bool scannedOnce = false;

  /// Android only: false until the user allows access to videos and music.
  bool permitted = !Platform.isAndroid;

  /// True when Android said no; the next step is the app's settings page.
  bool denied = false;
  String? error;

  List<MediaItem> get videos => items.where((m) => !m.isAudio).toList();
  List<MediaItem> get audio => items.where((m) => m.isAudio).toList();

  /// Folder path -> items in it, sorted by folder name.
  Map<String, List<MediaItem>> folders({bool? audio}) {
    final map = <String, List<MediaItem>>{};
    for (final m in items) {
      if (audio != null && m.isAudio != audio) continue;
      (map[m.folderPath] ??= []).add(m);
    }
    final keys = map.keys.toList()..sort((a, b) => p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase()));
    return {for (final k in keys) k: map[k]!};
  }

  static List<MediaItem> sorted(List<MediaItem> list, LibrarySort sort) {
    final l = [...list];
    switch (sort) {
      case LibrarySort.name:
        l.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case LibrarySort.date:
        l.sort((a, b) => (b.modified ?? DateTime(0)).compareTo(a.modified ?? DateTime(0)));
      case LibrarySort.size:
        l.sort((a, b) => b.size.compareTo(a.size));
    }
    return l;
  }

  /// Loads the library once (call when the home page appears).
  Future<void> ensureLoaded() async {
    if (scannedOnce || scanning) return;
    if (Platform.isAndroid) {
      permitted = await _invoke<bool>('hasPermission') ?? false;
      if (!permitted) {
        scannedOnce = true;
        notifyListeners();
        return;
      }
    }
    await refresh();
  }

  /// Android: shows the system permission prompt, then scans.
  Future<void> requestPermission() async {
    if (!Platform.isAndroid) return refresh();
    permitted = await _invoke<bool>('requestPermission') ?? false;
    denied = !permitted;
    notifyListeners();
    if (permitted) await refresh();
  }

  Future<void> openAppSettings() => _invoke<void>('openSettings');

  Future<void> refresh() async {
    if (scanning) return;
    scanning = true;
    error = null;
    notifyListeners();
    try {
      if (Platform.isAndroid) {
        final raw = await _channel.invokeListMethod<Map<Object?, Object?>>('query') ?? const [];
        items = raw.map(_fromAndroid).whereType<MediaItem>().toList();
      } else if (Platform.isIOS) {
        items = const []; // iOS keeps files inside apps; use Open video.
      } else {
        final roots = folderRoots;
        final found = await Isolate.run(() => _scanFolders(roots));
        items = [
          for (final f in found)
            MediaItem(
              path: f.$1,
              isAudio: f.$2,
              size: f.$3,
              modified: DateTime.fromMillisecondsSinceEpoch(f.$4),
            ),
        ];
      }
    } catch (e) {
      error = '$e';
    } finally {
      scanning = false;
      scannedOnce = true;
      notifyListeners();
    }
  }

  // ------------------------------------------------------- desktop folders
  static List<String> get defaultFolders {
    final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    if (home == null) return const [];
    return [for (final d in ['Videos', 'Music', 'Downloads', 'Desktop']) p.join(home, d)];
  }

  List<String> get folderRoots => settings.libraryFolders ?? defaultFolders;

  void addFolder(String dir) {
    final list = [...folderRoots.where((f) => !p.equals(f, dir)), dir];
    settings.libraryFolders = list;
    refresh();
  }

  void removeFolder(String dir) {
    settings.libraryFolders = folderRoots.where((f) => !p.equals(f, dir)).toList();
    items = items.where((m) => !p.isWithin(dir, m.path)).toList();
    notifyListeners();
  }

  // --------------------------------------------------------- thumbnails
  final _thumbs = <int, Future<Uint8List?>>{};

  /// A small preview picture (Android only; null elsewhere).
  Future<Uint8List?> thumbnail(MediaItem m) {
    final id = m.androidId;
    if (id == null || !Platform.isAndroid) return Future.value();
    if (_thumbs.length > 400) _thumbs.remove(_thumbs.keys.first);
    return _thumbs[id] ??= _channel
        .invokeMethod<Uint8List>('thumbnail', {'id': id, 'audio': m.isAudio})
        .catchError((Object _) => null);
  }

  // ------------------------------------------------------------ helpers
  Future<T?> _invoke<T>(String method) async {
    try {
      return await _channel.invokeMethod<T>(method);
    } on MissingPluginException {
      return null;
    }
  }

  static MediaItem? _fromAndroid(Map<Object?, Object?> m) {
    final path = m['path'] as String?;
    if (path == null || path.isEmpty) return null;
    final ms = (m['duration'] as num?)?.toInt() ?? 0;
    final mod = (m['modified'] as num?)?.toInt() ?? 0;
    return MediaItem(
      path: path,
      isAudio: m['audio'] == true,
      size: (m['size'] as num?)?.toInt() ?? 0,
      duration: ms > 0 ? Duration(milliseconds: ms) : null,
      modified: mod > 0 ? DateTime.fromMillisecondsSinceEpoch(mod * 1000) : null,
      androidId: (m['id'] as num?)?.toInt(),
      contentUri: m['uri'] as String?,
    );
  }
}

/// Runs in a background isolate: (path, isAudio, size, modifiedMs).
List<(String, bool, int, int)> _scanFolders(List<String> roots) {
  const maxFiles = 20000, maxDepth = 8;
  final out = <(String, bool, int, int)>[];
  final seen = <String>{};
  void walk(Directory d, int depth) {
    if (depth > maxDepth || out.length >= maxFiles) return;
    List<FileSystemEntity> entries;
    try {
      entries = d.listSync(followLinks: false);
    } catch (_) {
      return; // no access
    }
    for (final e in entries) {
      final name = p.basename(e.path);
      if (name.startsWith('.') || name.startsWith(r'$')) continue;
      if (e is Directory) {
        const skip = {'node_modules', 'AppData', 'build', 'Library'};
        if (!skip.contains(name)) walk(e, depth + 1);
      } else if (e is File) {
        final ext = p.extension(name).replaceFirst('.', '').toLowerCase();
        final audio = libraryAudioExtensions.contains(ext);
        if (!audio && !libraryVideoExtensions.contains(ext)) continue;
        if (!seen.add(e.path.toLowerCase())) continue;
        try {
          final st = e.statSync();
          if (st.size < 100 * 1024) continue; // skip tiny clips and sounds
          out.add((e.path, audio, st.size, st.modified.millisecondsSinceEpoch));
        } catch (_) {}
      }
    }
  }

  for (final r in roots) {
    final d = Directory(r);
    if (d.existsSync()) walk(d, 0);
  }
  return out;
}
