import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../app.dart';
import '../core/cap_engine.dart';
import '../core/subtitles.dart';

/// Reads a subtitle file (UTF-8, falling back to Latin-1) and hands its cues
/// to the AI translator so translation can run ahead of playback.
Future<void> loadSubtitleFile(String path, {String? title}) async {
  await Cap.engine.loadExternalSubtitle(path, title: title);
  try {
    final bytes = await File(path).readAsBytes();
    String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      text = latin1.decode(bytes);
    }
    Cap.translator.loadedSubtitleCues = parseSubtitles(text);
    if (Cap.translator.enabled) await Cap.translator.start();
  } catch (_) {
    Cap.translator.loadedSubtitleCues = null;
  }
}

Future<void> pickSubtitleTrackFile() async {
  final r = await FilePicker.pickFile(
      type: FileType.custom, allowedExtensions: ['srt', 'vtt', 'ass', 'ssa', 'sub']);
  final path = r?.path;
  if (path != null) await loadSubtitleFile(path);
}

/// Shows exactly one subtitle: picking a track (or Off) ends live
/// translation, so the original and the translation never appear together.
Future<void> selectSubtitleTrack(SubtitleTrack t) async {
  if (Cap.translator.enabled) await Cap.translator.stop();
  Cap.translator.loadedSubtitleCues = null;
  await Cap.engine.main.setSubtitleTrack(t);
}

class TracksMenuButton extends StatelessWidget {
  const TracksMenuButton({super.key, this.onOpen});

  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final e = Cap.engine;
    return PopupMenuButton<Object>(
      tooltip: 'Audio & subtitle tracks (B / V)',
      icon: const Icon(Icons.layers_outlined),
      onOpened: onOpen,
      onSelected: (v) async {
        if (v is AudioTrack) {
          await e.setAudioTrack(v);
        } else if (v is SubtitleTrack) {
          await selectSubtitleTrack(v);
        } else if (v == 'subfile') {
          await pickSubtitleTrackFile();
        }
      },
      itemBuilder: (_) {
        final st = e.main.state;
        final audio = st.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no');
        final subs = st.tracks.subtitle.where((t) => t.id != 'auto');
        return [
          const PopupMenuItem(enabled: false, child: Text('AUDIO TRACK', style: TextStyle(fontSize: 12))),
          for (final t in audio)
            CheckedPopupMenuItem(
              value: t,
              checked: st.track.audio.id == t.id,
              child: Text(trackLabel(t.title, t.language, t.id) +
                  (t.channelscount != null ? '  (${t.channelscount} ch)' : '')),
            ),
          const PopupMenuDivider(),
          const PopupMenuItem(enabled: false, child: Text('SUBTITLES', style: TextStyle(fontSize: 12))),
          for (final t in subs)
            CheckedPopupMenuItem(
              value: t,
              checked: st.track.subtitle.id == t.id,
              child: Text(t.id == 'no' ? 'Off' : trackLabel(t.title, t.language, t.id)),
            ),
          const PopupMenuItem(value: 'subfile', child: Text('Load subtitle file…')),
        ];
      },
    );
  }
}
