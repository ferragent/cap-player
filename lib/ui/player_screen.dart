import 'dart:io';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import '../app.dart';
import '../core/cap_engine.dart';
import '../core/names.dart';
import '../core/shortcuts.dart';
import '../core/theme.dart';
import '../services/media_library.dart';
import 'actions.dart';
import 'appearance_screen.dart';
import 'controls.dart';
import 'support.dart';
import 'wifi_screen.dart';

class PlayerScreen extends StatelessWidget {
  const PlayerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    final body = ListenableBuilder(
      listenable: Cap.engine,
      builder: (context, _) {
        applyOrientation();
        if (!Cap.engine.hasMedia) {
          return const CapKeyHandler(child: HomeView());
        }
        // Windows: the player changes many times a second (time, sync
        // status, track switches). Flutter's Windows accessibility bridge
        // can't keep up and crashes the app (flutter_windows.dll), so the
        // player is kept out of the accessibility tree on desktop.
        return ExcludeSemantics(
          excluding: desktop,
          child: Video(
            controller: Cap.engine.video,
            controls: (state) => ExcludeSemantics(
              excluding: desktop,
              child: CapControls(state: state),
            ),
            onEnterFullscreen: capEnterFullscreen,
            onExitFullscreen: capExitFullscreen,
            // Subtitles are drawn by CapControls (one at a time: the track or
            // its translation), so media_kit's own subtitle view stays off.
            subtitleViewConfiguration: const SubtitleViewConfiguration(
              visible: false,
            ),
          ),
        );
      },
    );
    return Scaffold(
      body: desktop
          ? DropTarget(
              onDragDone: (d) =>
                  handleDroppedFiles(d.files.map((f) => f.path).toList()),
              child: body,
            )
          : body,
    );
  }
}

// ======================================================================
// Home: a media library like VLC (Video · Music · Folders · History).
// ======================================================================

class HomeView extends StatefulWidget {
  const HomeView({super.key});

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  final _search = TextEditingController();
  bool _searching = false;

  MediaLibrary get lib => Cap.library;
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    lib.ensureLoaded();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) maybeAskForFeedback(context);
    });
    // Back from Android's app settings: check the permission again.
    _life = AppLifecycleListener(
      onResume: () {
        if (Platform.isAndroid && !lib.permitted) {
          lib.scannedOnce = false;
          lib.ensureLoaded();
        }
      },
    );
  }

  @override
  void dispose() {
    _life.dispose();
    _search.dispose();
    super.dispose();
  }

  LibrarySort get _sort => LibrarySort.values.firstWhere(
    (s) => s.name == Cap.settings.librarySort,
    orElse: () => LibrarySort.date,
  );

  List<MediaItem> _filter(List<MediaItem> list) {
    final q = _search.text.trim().toLowerCase();
    final l = q.isEmpty
        ? list
        : list.where((m) => m.path.toLowerCase().contains(q)).toList();
    return MediaLibrary.sorted(l, _sort);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = !isMobile;
    return DefaultTabController(
      length: 4,
      initialIndex: Cap.settings.libraryTab.clamp(0, 3),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([lib, Cap.settings]),
          builder: (context, _) => Column(
            children: [
              _header(context, desktop),
              if (Cap.settings.incognito) _incognitoBanner(context),
              _ContinueCard(onChanged: () => setState(() {})),
              TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                onTap: (i) => Cap.settings.libraryTab = i,
                tabs: [
                  Tab(text: 'Video${_count(lib.videos.length)}'),
                  Tab(text: 'Music${_count(lib.audio.length)}'),
                  const Tab(text: 'Folders'),
                  const Tab(text: 'History'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _libraryTab(_filter(lib.videos), empty: 'No videos found'),
                    _libraryTab(_filter(lib.audio), empty: 'No music found'),
                    _foldersTab(context),
                    _historyTab(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _count(int n) =>
      lib.scannedOnce && lib.permitted && n > 0 ? ' ($n)' : '';

  Widget _header(BuildContext context, bool desktop) {
    if (_searching) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: TextField(
          controller: _search,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Search videos and music',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => setState(() {
                _search.clear();
                _searching = false;
              }),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
      child: Row(
        children: [
          CapLogo(palette: Cap.logoPalette, size: 34, glow: false),
          const SizedBox(width: 10),
          Text(
            'Cap',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: () => setState(() => _searching = true),
          ),
          IconButton(
            tooltip: 'Open file (Ctrl+O)',
            icon: const Icon(Icons.folder_open),
            onPressed: pickAndOpen,
          ),
          if (desktop)
            IconButton(
              tooltip: 'Network stream (Ctrl+N)',
              icon: const Icon(Icons.link),
              onPressed: () => openUrlDialog(context),
            ),
          IconButton(
            tooltip: 'Join over Wi-Fi (watch or listen to another device)',
            icon: const Icon(Icons.wifi_tethering),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const WifiListenScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Colours',
            icon: Icon(Icons.palette_outlined, color: context.accent),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const AppearanceScreen()),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (v) {
              switch (v) {
                case 'refresh':
                  lib.refresh();
                case 'stream':
                  openUrlDialog(context);
                case 'incognito':
                  Cap.settings.incognito = !Cap.settings.incognito;
                case 'settings':
                  runAction(context, CapAction.settings, null);
                case 'help':
                  runAction(context, CapAction.help, null);
                case 'feedback':
                  showFeedbackSheet(context);
                case 'support':
                  showSupportSheet(context);
                default:
                  Cap.settings.librarySort = v;
                  setState(() {});
              }
            },
            itemBuilder: (_) => [
              for (final s in LibrarySort.values)
                CheckedPopupMenuItem(
                  value: s.name,
                  checked: _sort == s,
                  child: Text('Sort by ${s.name}'),
                ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'refresh',
                child: ListTile(
                  leading: Icon(Icons.refresh),
                  title: Text('Refresh library'),
                ),
              ),
              CheckedPopupMenuItem(
                value: 'incognito',
                checked: Cap.settings.incognito,
                child: const Text('Incognito mode'),
              ),
              const PopupMenuItem(
                value: 'settings',
                child: ListTile(
                  leading: Icon(Icons.settings),
                  title: Text('Preferences'),
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'feedback',
                child: ListTile(
                  leading: Icon(Icons.rate_review_outlined),
                  title: Text('Send feedback'),
                ),
              ),
              const PopupMenuItem(
                value: 'support',
                child: ListTile(
                  leading: Icon(Icons.favorite_outline),
                  title: Text('Support Cap'),
                ),
              ),
              if (desktop)
                const PopupMenuItem(
                  value: 'help',
                  child: ListTile(
                    leading: Icon(Icons.keyboard),
                    title: Text('Shortcuts'),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _incognitoBanner(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(
      color: Colors.white10,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      children: [
        const Icon(Icons.visibility_off_outlined, size: 18),
        const SizedBox(width: 8),
        const Expanded(
          child: Text('Incognito: nothing you play is remembered'),
        ),
        TextButton(
          onPressed: () => Cap.settings.incognito = false,
          child: const Text('Turn off'),
        ),
      ],
    ),
  );

  // ---------------------------------------------------------- tabs
  Widget _libraryTab(List<MediaItem> items, {required String empty}) {
    final state = _stateView(empty: empty, isEmpty: items.isEmpty);
    if (state != null) return state;
    return RefreshIndicator(
      onRefresh: lib.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: items.length,
        itemBuilder: (_, i) =>
            MediaTile(item: items[i], onTap: () => playFromLibrary(items[i])),
      ),
    );
  }

  /// Permission / scanning / error / empty states (null = show the list).
  Widget? _stateView({required String empty, required bool isEmpty}) {
    if (Platform.isAndroid && !lib.permitted) {
      return _EmptyState(
        icon: Icons.video_library_outlined,
        title: 'See all your videos and music',
        text:
            'Allow Cap to read the videos and music on this phone to list them here, like VLC. '
            'Nothing leaves your phone.',
        action: lib.denied ? 'Open app settings' : 'Allow access',
        onAction: lib.denied ? lib.openAppSettings : lib.requestPermission,
        secondary: lib.denied ? ('Try again', lib.requestPermission) : null,
      );
    }
    if (Platform.isIOS && isEmpty) {
      return const _EmptyState(
        icon: Icons.folder_open,
        title: 'Open a video',
        text: 'On iPhone, pick videos from Files with the folder button above.',
        action: 'Open video',
        onAction: pickAndOpen,
      );
    }
    if (lib.scanning && isEmpty)
      return const Center(child: CircularProgressIndicator());
    if (lib.error != null && isEmpty) {
      return _EmptyState(
        icon: Icons.error_outline,
        title: 'Could not read the library',
        text: lib.error!,
        action: 'Retry',
        onAction: lib.refresh,
      );
    }
    if (isEmpty) {
      return _EmptyState(
        icon: Icons.movie_outlined,
        title: _search.text.isEmpty
            ? empty
            : 'Nothing matches "${_search.text}"',
        text: isMobile
            ? 'Videos you download or record will show up here.'
            : 'Cap looks in: ${lib.folderRoots.map(p.basename).join(', ')}. Add more in Folders.',
        action: 'Open video',
        onAction: pickAndOpen,
      );
    }
    return null;
  }

  Widget _foldersTab(BuildContext context) {
    final folders = lib.folders();
    final desktop = !isMobile;
    final state = desktop
        ? null
        : _stateView(empty: 'No folders with media', isEmpty: folders.isEmpty);
    if (state != null) return state;
    final q = _search.text.trim().toLowerCase();
    final shown = folders.entries
        .where((e) => q.isEmpty || e.key.toLowerCase().contains(q))
        .toList();
    return RefreshIndicator(
      onRefresh: lib.refresh,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (desktop) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Text(
                    'Library folders',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const Spacer(),
                  TextButton.icon(
                    icon: const Icon(Icons.create_new_folder_outlined),
                    label: const Text('Add folder'),
                    onPressed: () async {
                      final uri = await FilePicker.pickDirectory(
                        dialogTitle: 'Add a folder to the library',
                      );
                      if (uri != null)
                        lib.addFolder(
                          uri.isScheme('file')
                              ? uri.toFilePath()
                              : uri.toString(),
                        );
                    },
                  ),
                ],
              ),
            ),
            for (final r in lib.folderRoots)
              ListTile(
                dense: true,
                leading: const Icon(Icons.folder_special_outlined),
                title: Text(r, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  tooltip: 'Remove from library',
                  icon: const Icon(Icons.close),
                  onPressed: () => lib.removeFolder(r),
                ),
              ),
            if (lib.scanning) const LinearProgressIndicator(),
            const Divider(),
          ],
          for (final e in shown)
            ListTile(
              leading: Icon(Icons.folder, color: context.accent, size: 36),
              title: Text(
                p.basename(e.key),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${e.value.length} ${e.value.length == 1 ? 'file' : 'files'} · ${e.key}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => FolderScreen(folder: e.key),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _historyTab(BuildContext context) {
    final recent = Cap.settings.recentFiles;
    if (recent.isEmpty) {
      return _EmptyState(
        icon: Icons.history,
        title: Cap.settings.incognito
            ? 'Incognito is on'
            : 'Nothing played yet',
        text: 'Videos you play show up here with where you stopped.',
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: Cap.settings.clearRecent,
            child: const Text('Clear history'),
          ),
        ),
        for (final r in recent)
          ListTile(
            leading: Icon(
              r.contains('://') ? Icons.public : Icons.movie_outlined,
            ),
            title: Text(
              displayName(r),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: _resumeText(context, r),
            onTap: () => Cap.engine.open(r),
          ),
      ],
    );
  }
}

Widget? _resumeText(BuildContext context, String uri) {
  final pos = Cap.settings.resumePositionFor(uri);
  if (pos == null) return null;
  return Text(
    'Resume at ${pos.inHours > 0 ? '${pos.inHours}h ' : ''}${pos.inMinutes % 60}m',
    style: TextStyle(color: context.accent),
  );
}

/// Plays a library item with the rest of its folder as the playlist.
Future<void> playFromLibrary(MediaItem item) async {
  final siblings =
      Cap.library.items
          .where(
            (m) => m.isAudio == item.isAudio && m.folderPath == item.folderPath,
          )
          .toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final index = siblings.indexWhere((m) => m.path == item.path);
  await Cap.engine.openAll(
    siblings.map((m) => m.playUri).toList(),
    index: index < 0 ? 0 : index,
  );
}

/// "Continue watching": the last thing played, with where you stopped.
class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.onChanged});
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    if (Cap.settings.incognito) return const SizedBox.shrink();
    final uri = Cap.settings.recentFiles.cast<String?>().firstWhere(
      (u) => Cap.settings.resumePositionFor(u!) != null,
      orElse: () => null,
    );
    if (uri == null) return const SizedBox.shrink();
    final pos = Cap.settings.resumePositionFor(uri)!;
    final item = Cap.library.items.cast<MediaItem?>().firstWhere(
      (m) => m!.path == uri,
      orElse: () => null,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Cap.engine.open(uri),
          child: Row(
            children: [
              SizedBox(
                width: 112,
                height: 63,
                child: item != null
                    ? _Thumb(item: item)
                    : _ThumbPlaceholder(audio: false, label: ''),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Continue watching',
                      style: TextStyle(color: context.accent, fontSize: 12),
                    ),
                    Text(
                      displayName(uri),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      'Stopped at ${fmtDuration(pos)}',
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Resume',
                icon: Icon(
                  Icons.play_circle_fill,
                  color: context.accent,
                  size: 36,
                ),
                onPressed: () => Cap.engine.open(uri),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// All media in one folder.
class FolderScreen extends StatelessWidget {
  const FolderScreen({super.key, required this.folder});
  final String folder;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(p.basename(folder))),
      body: ListenableBuilder(
        listenable: Cap.library,
        builder: (context, _) {
          final items =
              (Cap.library.folders()[folder] ?? const <MediaItem>[]).toList()
                ..sort(
                  (a, b) =>
                      a.name.toLowerCase().compareTo(b.name.toLowerCase()),
                );
          return ListView(
            children: [
              if (items.isNotEmpty)
                ListTile(
                  leading: Icon(Icons.playlist_play, color: context.accent),
                  title: const Text('Play all'),
                  onTap: () {
                    Navigator.pop(context);
                    Cap.engine.openAll(items.map((m) => m.playUri).toList());
                  },
                ),
              for (final m in items)
                MediaTile(
                  item: m,
                  onTap: () {
                    Navigator.pop(context);
                    playFromLibrary(m);
                  },
                ),
            ],
          );
        },
      ),
    );
  }
}

class MediaTile extends StatelessWidget {
  const MediaTile({super.key, required this.item, required this.onTap});
  final MediaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final resume = Cap.settings.resumePositionFor(item.path);
    final dur = item.duration;
    final info = [
      if (dur != null) fmtDuration(dur),
      if (item.size > 0) _size(item.size),
      item.folderName,
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: item.isAudio ? 56 : 112,
                height: item.isAudio ? 56 : 63,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _Thumb(item: item),
                    if (resume != null && dur != null && dur.inMilliseconds > 0)
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          value: (resume.inMilliseconds / dur.inMilliseconds)
                              .clamp(0, 1),
                          backgroundColor: Colors.black45,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(
                    info,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  if (resume != null)
                    Text(
                      'Resume at ${fmtDuration(resume)}',
                      style: TextStyle(color: context.accent, fontSize: 12),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _size(int b) {
    if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(1)} GB';
    if (b >= 1 << 20) return '${(b / (1 << 20)).round()} MB';
    return '${(b / 1024).round()} KB';
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.item});
  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    if (item.androidId == null)
      return _ThumbPlaceholder(audio: item.isAudio, label: item.extension);
    return FutureBuilder<Uint8List?>(
      future: Cap.library.thumbnail(item),
      builder: (_, snap) {
        final bytes = snap.data;
        if (bytes == null)
          return _ThumbPlaceholder(audio: item.isAudio, label: item.extension);
        return Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
      },
    );
  }
}

class _ThumbPlaceholder extends StatelessWidget {
  const _ThumbPlaceholder({required this.audio, required this.label});
  final bool audio;
  final String label;

  @override
  Widget build(BuildContext context) {
    final pal = Cap.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            pal.accent.withValues(alpha: .35),
            pal.end.withValues(alpha: .25),
          ],
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(audio ? Icons.music_note : Icons.movie, color: Colors.white70),
            if (label.isNotEmpty)
              Text(
                label,
                style: const TextStyle(fontSize: 9, color: Colors.white60),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
    this.onAction,
    this.secondary,
  });
  final IconData icon;
  final String title, text;
  final String? action;
  final VoidCallback? onAction;
  final (String, VoidCallback)? secondary;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 56, color: context.accent),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white60),
              ),
              if (action != null) ...[
                const SizedBox(height: 16),
                FilledButton(onPressed: onAction, child: Text(action!)),
              ],
              if (secondary != null)
                TextButton(
                  onPressed: secondary!.$2,
                  child: Text(secondary!.$1),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
