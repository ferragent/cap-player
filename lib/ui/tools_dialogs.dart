import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/cap_engine.dart';
import '../core/names.dart';
import 'actions.dart';

/// Playlist (Ctrl+L): jump, remove, add files.
Future<void> showPlaylistSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 720, maxHeight: 640),
      builder: (_) => ListenableBuilder(
        listenable: Cap.engine,
        builder: (context, _) {
          final e = Cap.engine;
          return Column(children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                Text('Playlist (${e.queue.length})', style: Theme.of(context).textTheme.titleLarge),
                const Spacer(),
                TextButton.icon(
                  onPressed: () async {
                    final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: videoExtensions);
                    final paths = r.map((f) => f.path).whereType<String>().toList();
                    if (paths.isNotEmpty) await e.addToQueue(paths);
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add files'),
                ),
              ]),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: e.queue.length,
                itemBuilder: (_, i) {
                  final current = i == e.queueIndex;
                  return ListTile(
                    leading: Icon(current ? Icons.play_arrow : Icons.movie_outlined, color: current ? context.accent : null),
                    title: Text(displayName(e.queue[i].uri),
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: current ? FontWeight.w700 : null)),
                    trailing: current
                        ? null
                        : IconButton(icon: const Icon(Icons.close), tooltip: 'Remove', onPressed: () => e.removeFromQueue(i)),
                    onTap: () => e.jumpTo(i),
                  );
                },
              ),
            ),
          ]);
        },
      ),
    );

/// Media information (Ctrl+I), like VLC's Codec Information tab.
Future<void> showMediaInfo(BuildContext context) async {
  final info = await Cap.engine.mediaInfo();
  final chapters = await Cap.engine.chapters();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (c) => AlertDialog(
      title: const Text('Media information'),
      content: SizedBox(
        width: 520,
        child: ListView(shrinkWrap: true, children: [
          for (final kv in info.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 150, child: Text(kv.key, style: const TextStyle(color: Colors.white54))),
                Expanded(child: SelectableText(kv.value)),
              ]),
            ),
          if (chapters.isNotEmpty) ...[
            const Divider(),
            const Text('Chapters', style: TextStyle(fontWeight: FontWeight.w600)),
            for (final ch in chapters)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Text(fmtDuration(ch.time)),
                title: Text(ch.title),
                onTap: () {
                  Cap.engine.seek(ch.time);
                  Navigator.pop(c);
                },
              ),
          ],
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => Clipboard.setData(
              ClipboardData(text: info.entries.map((e) => '${e.key}: ${e.value}').join('\n'))),
          child: const Text('Copy'),
        ),
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close')),
      ],
    ),
  );
}

/// Jump to time (Ctrl+T). Accepts 1:23:45, 23:45, 90 (seconds) or 45%.
Future<void> showJumpToTime(BuildContext context) async {
  final ctrl = TextEditingController(text: fmtDuration(Cap.engine.main.state.position));
  final v = await showDialog<String>(
    context: context,
    useRootNavigator: true,
    builder: (c) => AlertDialog(
      title: const Text('Jump to time'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'hh:mm:ss, mm:ss, seconds or 50%'),
        onSubmitted: (s) => Navigator.pop(c, s),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Go')),
      ],
    ),
  );
  if (v == null) return;
  final t = parseTimeInput(v, Cap.engine.main.state.duration);
  if (t != null) await Cap.engine.seek(t);
}

Duration? parseTimeInput(String s, Duration total) {
  s = s.trim();
  if (s.endsWith('%')) {
    final pct = double.tryParse(s.substring(0, s.length - 1));
    return pct == null ? null : total * (pct.clamp(0, 100) / 100);
  }
  final parts = s.split(':').map((x) => int.tryParse(x.trim())).toList();
  if (parts.isEmpty || parts.any((x) => x == null)) return null;
  var secs = 0;
  for (final x in parts) {
    secs = secs * 60 + x!;
  }
  return Duration(seconds: secs);
}
