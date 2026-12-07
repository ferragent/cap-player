import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import '../app.dart';
import '../core/cap_engine.dart';
import '../core/shortcuts.dart';
import 'context_menu.dart';
import 'couple_sheet.dart';
import 'effects_sheet.dart';
import 'help_dialog.dart';
import 'services_screen.dart';
import 'settings_screen.dart';
import 'subtitles_dialog.dart';
import 'tools_dialogs.dart';
import 'tracks_menu.dart';

const videoExtensions = [
  'mp4', 'mkv', 'avi', 'mov', 'wmv', 'flv', 'webm', 'm4v', 'mpg', 'mpeg', 'ts',
  'm2ts', 'mts', '3gp', 'ogv', 'vob', 'divx', 'rm', 'rmvb', 'asf', 'f4v',
  'mp3', 'flac', 'wav', 'aac', 'm4a', 'ogg', 'opus', 'wma', 'ac3', 'dts', 'mka',
  'm3u', 'm3u8',
];

Future<void> pickAndOpen() async {
  final r = await FilePicker.pickFiles(
    type: Platform.isIOS ? FileType.video : FileType.custom,
    allowedExtensions: Platform.isIOS ? null : videoExtensions,
  );
  final paths = r.map((f) => f.path).whereType<String>().toList();
  if (paths.isNotEmpty) await Cap.engine.openAll(paths);
}

const subtitleExtensions = ['srt', 'vtt', 'ass', 'ssa', 'sub'];

bool _isMedia(String path) => videoExtensions.contains(p.extension(path).replaceFirst('.', '').toLowerCase());

/// Open every media file in a folder (sorted by name), like VLC's Open Folder.
Future<void> pickFolderAndOpen() async {
  final uri = await FilePicker.pickDirectory(dialogTitle: 'Open folder');
  if (uri == null) return;
  final dir = uri.isScheme('file') ? uri.toFilePath() : uri.toString();
  final files = Directory(dir)
      .listSync()
      .whereType<File>()
      .map((f) => f.path)
      .where(_isMedia)
      .toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  if (files.isEmpty) return Cap.engine.osd('No media files in that folder');
  await Cap.engine.openAll(files);
}

/// Files dropped on the window: subtitles load onto the current video,
/// media files play (or join the playlist with Ctrl held).
Future<void> handleDroppedFiles(List<String> paths) async {
  final subs = paths.where((x) => subtitleExtensions.contains(p.extension(x).replaceFirst('.', '').toLowerCase()));
  final media = paths.where(_isMedia).toList();
  if (subs.isNotEmpty && Cap.engine.hasMedia) await loadSubtitleFile(subs.first);
  if (media.isEmpty) return;
  if (Cap.engine.hasMedia && HardwareKeyboard.instance.isControlPressed) {
    await Cap.engine.addToQueue(media);
  } else {
    await Cap.engine.openAll(media);
  }
}

Future<void> openUrlDialog(BuildContext context) async {
  final ctrl = TextEditingController();
  var incognito = Cap.settings.incognito;
  final url = await showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => AlertDialog(
        title: const Text('Open network stream'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(
                hintText: 'https://…  rtsp://…  (HLS, DASH, HTTP, RTSP, RTMP)'),
            onSubmitted: (v) => Navigator.pop(c, v),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.visibility_off_outlined),
            title: const Text('Incognito'),
            subtitle: const Text('Not saved in Recent, resume or history'),
            value: incognito,
            onChanged: (v) => setState(() => incognito = v),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Play')),
        ],
      ),
    ),
  );
  if (url != null && url.trim().isNotEmpty) {
    await Cap.engine.openAll([url.trim()], incognito: incognito);
  }
}

// --------------------------------------------------------- orientation
/// Player rotation modes (mobile), like VLC's rotation lock.
const orientationModes = ['auto', 'landscape', 'portrait'];

IconData orientationIcon(String mode) => switch (mode) {
      'landscape' => Icons.stay_current_landscape,
      'portrait' => Icons.stay_current_portrait,
      _ => Icons.screen_rotation,
    };

String orientationLabel(String mode) => switch (mode) {
      'landscape' => 'Locked to landscape',
      'portrait' => 'Locked to portrait',
      _ => 'Rotate with phone',
    };

String? _appliedOrientation;

/// Applies the rotation setting while a video is open; the home page
/// always follows the phone.
Future<void> applyOrientation({bool force = false}) async {
  if (!(Platform.isAndroid || Platform.isIOS)) return;
  final mode = Cap.engine.hasMedia ? Cap.settings.orientation : 'auto';
  if (!force && mode == _appliedOrientation) return;
  _appliedOrientation = mode;
  await SystemChrome.setPreferredOrientations(switch (mode) {
    'landscape' => [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    'portrait' => [DeviceOrientation.portraitUp],
    _ => [],
  });
}

Future<void> cycleOrientation() async {
  final s = Cap.settings;
  s.orientation = orientationModes[(orientationModes.indexOf(s.orientation) + 1) % orientationModes.length];
  await applyOrientation(force: true);
  Cap.engine.osd(orientationLabel(s.orientation));
}

/// Fullscreen on phones: hide system bars but keep the rotation setting
/// (media_kit would otherwise force landscape).
Future<void> capEnterFullscreen() async {
  if (Platform.isAndroid || Platform.isIOS) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky, overlays: []);
    await applyOrientation(force: true);
  } else {
    await defaultEnterNativeFullscreen();
  }
}

Future<void> capExitFullscreen() async {
  if (Platform.isAndroid || Platform.isIOS) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
    await applyOrientation(force: true);
  } else {
    await defaultExitNativeFullscreen();
  }
}

Future<void> takeSnapshot() async {
  final e = Cap.engine;
  final bytes = await e.screenshot();
  if (bytes == null) return e.osd('Snapshot failed');
  Directory dir;
  if (Platform.isAndroid || Platform.isIOS) {
    dir = await getApplicationDocumentsDirectory();
  } else {
    dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
  }
  final name = p.basenameWithoutExtension(e.currentUri ?? 'cap');
  final f = File(p.join(dir.path,
      'Cap_${name}_${fmtDuration(e.main.state.position).replaceAll(':', '-')}.png'));
  await f.writeAsBytes(bytes);
  e.osd('Snapshot saved: ${f.path}');
}

/// Executes a [CapAction]. [video] is the Video widget state (for fullscreen).
Future<void> runAction(BuildContext context, CapAction a, VideoState? video, {VoidCallback? openMenu}) async {
  final e = Cap.engine;
  const s = Duration(seconds: 1);
  switch (a) {
    case CapAction.playPause: await e.playOrPause();
    case CapAction.stop:
      if (video?.isFullscreen() ?? false) await video!.exitFullscreen();
      await e.stop();
    case CapAction.fullscreen: await video?.toggleFullscreen();
    case CapAction.exitFullscreen:
      if (video?.isFullscreen() ?? false) await video!.exitFullscreen();
    case CapAction.seekBack3: await e.seekRelative(-s * 3);
    case CapAction.seekFwd3: await e.seekRelative(s * 3);
    case CapAction.seekBack10: await e.seekRelative(-s * 10);
    case CapAction.seekFwd10: await e.seekRelative(s * 10);
    case CapAction.seekBack60: await e.seekRelative(-s * 60);
    case CapAction.seekFwd60: await e.seekRelative(s * 60);
    case CapAction.seekBack300: await e.seekRelative(-s * 300);
    case CapAction.seekFwd300: await e.seekRelative(s * 300);
    case CapAction.volUp: await e.nudgeVolume(5);
    case CapAction.volDown: await e.nudgeVolume(-5);
    case CapAction.mute: await e.toggleMute();
    case CapAction.slower: await e.setRate(e.rate - 0.25);
    case CapAction.faster: await e.setRate(e.rate + 0.25);
    case CapAction.slowerFine: await e.setRate(e.rate - 0.05);
    case CapAction.fasterFine: await e.setRate(e.rate + 0.05);
    case CapAction.normalSpeed: await e.setRate(1);
    case CapAction.nextFrame: await e.frameStep();
    case CapAction.prevFrame: await e.frameBackStep();
    case CapAction.next: await e.next();
    case CapAction.previous: await e.previous();
    case CapAction.cycleAudio: await e.cycleAudioTrack();
    case CapAction.cycleSubtitle: await e.cycleSubtitleTrack();
    case CapAction.subDelayMinus: await e.nudgeSubtitleDelay(-50);
    case CapAction.subDelayPlus: await e.nudgeSubtitleDelay(50);
    case CapAction.audioDelayMinus: await e.nudgeAudioDelay(-50);
    case CapAction.audioDelayPlus: await e.nudgeAudioDelay(50);
    case CapAction.aspectRatio: await e.cycleAspectRatio();
    case CapAction.zoom: await e.cycleZoom();
    case CapAction.rotate: await e.rotate();
    case CapAction.deinterlace: await e.toggleDeinterlace();
    case CapAction.snapshot: await takeSnapshot();
    case CapAction.loop: await e.cycleLoop();
    case CapAction.abRepeat: e.abRepeat();
    case CapAction.showTime:
      e.osd('${fmtDuration(e.main.state.position)} / ${fmtDuration(e.main.state.duration)}');
    case CapAction.openFile: await pickAndOpen();
    case CapAction.openUrl: if (context.mounted) await openUrlDialog(context);
    case CapAction.onlineSubtitles: if (context.mounted) await showSubtitlesDialog(context);
    case CapAction.aiTranslate:
      await Cap.translator.toggle();
      if (Cap.translator.status.isNotEmpty && !Cap.translator.enabled) {
        e.osd(Cap.translator.status);
      }
    case CapAction.couplePanel: if (context.mounted) await showCoupleSheet(context);
    case CapAction.nightMode: await e.toggleNightMode();
    case CapAction.dialogueBoost: await e.toggleDialogueBoost();
    case CapAction.equalizer: if (context.mounted) await showEffectsSheet(context);
    case CapAction.settings:
      if (context.mounted) {
        await Navigator.of(context, rootNavigator: true)
            .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
      }
    case CapAction.help: if (context.mounted) await showHelpDialog(context);
    case CapAction.quit:
      await e.dispose();
      await SystemNavigator.pop();
      exit(0);
    case CapAction.playlist: if (context.mounted) await showPlaylistSheet(context);
    case CapAction.mediaInfo: if (e.hasMedia && context.mounted) await showMediaInfo(context);
    case CapAction.jumpToTime: if (e.hasMedia && context.mounted) await showJumpToTime(context);
    case CapAction.openFolder: await pickFolderAndOpen();
    case CapAction.alwaysOnTop:
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        alwaysOnTop = !alwaysOnTop;
        await windowManager.setAlwaysOnTop(alwaysOnTop);
        e.osd('Always on top ${alwaysOnTop ? 'on' : 'off'}');
      }
    case CapAction.onlineServices:
      if (context.mounted) {
        await Navigator.of(context, rootNavigator: true)
            .push(MaterialPageRoute<void>(builder: (_) => const ServicesScreen()));
      }
    case CapAction.nextChapter: await e.seekChapter(1);
    case CapAction.prevChapter: await e.seekChapter(-1);
    case CapAction.contextMenu: openMenu?.call();
    case CapAction.jump0: await e.seekPercent(0);
    case CapAction.jump1: await e.seekPercent(.1);
    case CapAction.jump2: await e.seekPercent(.2);
    case CapAction.jump3: await e.seekPercent(.3);
    case CapAction.jump4: await e.seekPercent(.4);
    case CapAction.jump5: await e.seekPercent(.5);
    case CapAction.jump6: await e.seekPercent(.6);
    case CapAction.jump7: await e.seekPercent(.7);
    case CapAction.jump8: await e.seekPercent(.8);
    case CapAction.jump9: await e.seekPercent(.9);
  }
}

/// Wraps [child] so key presses run CAP actions.
class CapKeyHandler extends StatelessWidget {
  const CapKeyHandler({super.key, required this.child, this.video, this.openMenu});

  final Widget child;
  final VideoState? video;
  final VoidCallback? openMenu;

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        // Don't steal keys from text fields.
        final primary = FocusManager.instance.primaryFocus?.context?.widget;
        if (primary is EditableText) return KeyEventResult.ignored;
        final a = actionFor(event);
        if (a == null) return KeyEventResult.ignored;
        runAction(context, a, video, openMenu: openMenu);
        return KeyEventResult.handled;
      },
      child: child,
    );
  }
}
