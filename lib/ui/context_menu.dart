import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app.dart';
import '../core/cap_engine.dart';
import '../core/languages.dart';
import '../core/shortcuts.dart';
import '../core/names.dart';
import 'actions.dart';
import 'tracks_menu.dart';

/// VLC-style options menu (opened by mouse click / right click / Menu key).
List<Widget> buildCapMenu(BuildContext context, VideoState? video) {
  final e = Cap.engine;
  final st = e.main.state;
  final t = Cap.translator;
  final s = Cap.settings;
  void run(CapAction a) => runAction(context, a, video);

  Widget item(String label, CapAction a, {IconData? icon, bool checked = false}) {
    final key = defaultBindings.where((b) => b.action == a);
    return MenuItemButton(
      leadingIcon: checked ? const Icon(Icons.check, size: 18) : Icon(icon, size: 18),
      trailingIcon: key.isEmpty
          ? null
          : Text(key.first.keys, style: const TextStyle(color: Colors.white38, fontSize: 12)),
      onPressed: () => run(a),
      child: Text(label),
    );
  }

  Widget sub(String label, IconData icon, List<Widget> children) =>
      SubmenuButton(leadingIcon: Icon(icon, size: 18), menuChildren: children, child: Text(label));

  final audio = st.tracks.audio.where((x) => x.id != 'auto' && x.id != 'no').toList();
  final subs = st.tracks.subtitle.where((x) => x.id != 'auto').toList();
  final isDesktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  return [
    if (e.hasMedia) ...[
      item(st.playing ? 'Pause' : 'Play', CapAction.playPause, icon: st.playing ? Icons.pause : Icons.play_arrow),
      item('Stop', CapAction.stop, icon: Icons.stop),
      item('Previous', CapAction.previous, icon: Icons.skip_previous),
      item('Next', CapAction.next, icon: Icons.skip_next),
      const Divider(height: 1),
      sub('Playback', Icons.play_circle_outline, [
        sub('Speed', Icons.speed, [
          for (final r in [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 3.0])
            MenuItemButton(
              leadingIcon: Icon(e.rate == r ? Icons.check : null, size: 18),
              onPressed: () => e.setRate(r),
              child: Text(r == 1 ? 'Normal' : '${r}x'),
            ),
        ]),
        item('Jump forward 10 s', CapAction.seekFwd10, icon: Icons.forward_10),
        item('Jump backward 10 s', CapAction.seekBack10, icon: Icons.replay_10),
        item('Jump to time…', CapAction.jumpToTime, icon: Icons.av_timer),
        item('Next chapter', CapAction.nextChapter, icon: Icons.bookmark_outline),
        item('Previous chapter', CapAction.prevChapter, icon: Icons.bookmark_border),
        item('Loop: ${e.loop.name}', CapAction.loop, icon: Icons.repeat),
        item(e.abA == null ? 'A-B repeat: set A' : e.abB == null ? 'A-B repeat: set B' : 'A-B repeat: clear',
            CapAction.abRepeat, icon: Icons.compare_arrows),
        sub('Sleep timer', Icons.bedtime_outlined, [
          for (final m in [15, 30, 45, 60, 90])
            MenuItemButton(onPressed: () => e.setSleepTimer(Duration(minutes: m)), child: Text('$m minutes')),
          MenuItemButton(onPressed: () => e.setSleepTimer(null), child: const Text('Off')),
        ]),
      ]),
      sub('Audio', Icons.volume_up_outlined, [
        sub('Audio track', Icons.audiotrack, [
          for (final x in audio)
            MenuItemButton(
              leadingIcon: Icon(st.track.audio.id == x.id ? Icons.check : null, size: 18),
              onPressed: () => e.setAudioTrack(x),
              child: Text(trackLabel(x.title, x.language, x.id)),
            ),
          if (audio.isEmpty) const MenuItemButton(child: Text('No audio tracks')),
        ]),
        if (isDesktop)
          sub('Audio device', Icons.speaker, [
            for (final d in e.devices)
              MenuItemButton(
                leadingIcon: Icon(e.mainOutput.device.name == d.name ? Icons.check : null, size: 18),
                onPressed: () => e.setMainDevice(d),
                child: Text(d.name == 'auto' ? 'System default' : (d.description.isNotEmpty ? d.description : d.name)),
              ),
          ]),
        item(e.coupleMode ? 'Couple / group mode (${e.listenerCount} headphones)…' : 'Couple / group mode: many headphones…', CapAction.couplePanel,
            icon: Icons.headphones),
        item('Volume up', CapAction.volUp, icon: Icons.volume_up),
        item('Volume down', CapAction.volDown, icon: Icons.volume_down),
        item(e.muted ? 'Unmute' : 'Mute', CapAction.mute, icon: Icons.volume_off),
        item('Night mode', CapAction.nightMode, icon: Icons.nightlight_outlined, checked: e.nightMode),
        item('Dialogue boost', CapAction.dialogueBoost, icon: Icons.record_voice_over_outlined, checked: e.dialogueBoost),
      ]),
      sub('Video', Icons.movie_outlined, [
        item('Fullscreen', CapAction.fullscreen, icon: Icons.fullscreen),
        sub('Aspect ratio', Icons.aspect_ratio, [
          for (final a in CapEngine.aspectRatios)
            MenuItemButton(onPressed: () => e.setAspectRatio(a), child: Text(a == 'no' ? 'Default' : a)),
        ]),
        item('Zoom', CapAction.zoom, icon: Icons.zoom_in),
        item('Rotate 90°', CapAction.rotate, icon: Icons.rotate_right),
        item('Deinterlace', CapAction.deinterlace, icon: Icons.blur_linear, checked: e.deinterlace),
        item('Take snapshot', CapAction.snapshot, icon: Icons.camera_alt_outlined),
        if (isDesktop) item('Always on top', CapAction.alwaysOnTop, icon: Icons.push_pin_outlined, checked: alwaysOnTop),
      ]),
      sub('Subtitle', Icons.subtitles_outlined, [
        sub('Subtitle track', Icons.closed_caption_outlined, [
          for (final x in subs)
            MenuItemButton(
              leadingIcon: Icon(st.track.subtitle.id == x.id ? Icons.check : null, size: 18),
              onPressed: () => selectSubtitleTrack(x),
              child: Text(x.id == 'no' ? 'Off' : trackLabel(x.title, x.language, x.id)),
            ),
        ]),
        MenuItemButton(
          leadingIcon: const Icon(Icons.file_open_outlined, size: 18),
          onPressed: pickSubtitleTrackFile,
          child: const Text('Add subtitle file…'),
        ),
        item('Find subtitles online…', CapAction.onlineSubtitles, icon: Icons.cloud_download_outlined),
        item(t.enabled ? 'AI translation: on' : 'AI translation (${langByCode(s.targetLanguage).name})',
            CapAction.aiTranslate, icon: Icons.translate, checked: t.enabled),
        sub('Translate into', Icons.language, [
          for (final l in languages)
            MenuItemButton(
              leadingIcon: Icon(s.targetLanguage == l.code ? Icons.check : null, size: 18),
              onPressed: () async {
                s.targetLanguage = l.code;
                if (t.enabled) await t.start();
              },
              child: Text(l.label),
            ),
        ]),
        if (t.enabled)
          MenuItemButton(
            leadingIcon: const Icon(Icons.save_alt, size: 18),
            onPressed: () async {
              final path = await t.exportSrt();
              e.osd(path == null ? 'Nothing translated yet' : 'Saved $path');
            },
            child: const Text('Save translation as .srt'),
          ),
        item('Delay -50 ms', CapAction.subDelayMinus, icon: Icons.remove),
        item('Delay +50 ms', CapAction.subDelayPlus, icon: Icons.add),
      ]),
      const Divider(height: 1),
    ],
    sub('Media', Icons.folder_open, [
      item('Open file…', CapAction.openFile, icon: Icons.insert_drive_file_outlined),
      if (isDesktop) item('Open folder…', CapAction.openFolder, icon: Icons.folder_outlined),
      item('Open network stream…', CapAction.openUrl, icon: Icons.link),
      sub('Recent media', Icons.history, [
        for (final r in s.recentFiles.take(10))
          MenuItemButton(onPressed: () => e.open(r), child: Text(displayName(r))),
        if (s.recentFiles.isEmpty) const MenuItemButton(child: Text('Nothing yet')),
      ]),
    ]),
    sub('Tools', Icons.build_outlined, [
      item('Playlist', CapAction.playlist, icon: Icons.queue_music),
      item('Media information', CapAction.mediaInfo, icon: Icons.info_outline),
      item('Effects & filters', CapAction.equalizer, icon: Icons.equalizer),
      item('Online services…', CapAction.onlineServices, icon: Icons.cloud_outlined),
      item('Keyboard shortcuts', CapAction.help, icon: Icons.keyboard),
      item('Preferences', CapAction.settings, icon: Icons.settings_outlined),
    ]),
    if (isDesktop) item('Quit', CapAction.quit, icon: Icons.exit_to_app),
  ];
}

/// Tracks the window's always-on-top state (desktop).
bool alwaysOnTop = false;
