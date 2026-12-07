import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'services/app_icon.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    await windowManager.ensureInitialized();
  }
  await Cap.init();
  runApp(const CapApp());
  // Windows: draw the window/taskbar icon in the chosen logo colours.
  if (Platform.isWindows && Cap.logoPalette.id != 'cap') AppIcon.apply(Cap.logoPalette);
  // "Open with CAP" / drag onto the .exe passes file paths as arguments.
  final files = args.where((a) => !a.startsWith('-')).toList();
  final testing = Platform.isWindows &&
      (Platform.environment.containsKey('CAP_TEST_SHARE') || Platform.environment.containsKey('CAP_TEST_JOIN'));
  if (files.isNotEmpty) {
    Cap.engine.openAll(files, incognito: testing);
  } else if (!testing) {
    // Like VLC: come back to the video you were watching, paused at the spot.
    Cap.engine.restoreLastSession();
  }
  if (Platform.isWindows) _testHooks();
  // Save the position whenever the app is hidden or closed.
  AppLifecycleListener(
    onHide: Cap.engine.saveNow,
    onPause: Cap.engine.saveNow,
    onDetach: Cap.engine.saveNow,
  );
}

/// Windows-only hooks for testing "Join over Wi-Fi" with two Cap windows on
/// one PC: CAP_TEST_SHARE=port:pin shares; CAP_TEST_JOIN=host:port:pin joins
/// and writes the measured drift once a second to CAP_TEST_LOG.
void _testHooks() {
  final env = Platform.environment;
  final share = env['CAP_TEST_SHARE']?.split(':');
  if (share != null && share.length == 2) {
    Cap.wifiHost.start(port: int.parse(share[0]), fixedPin: share[1]);
    if (env.containsKey('CAP_TEST_MUTE')) Cap.engine.main.setVolume(0);
  }
  final join = env['CAP_TEST_JOIN']?.split(':');
  if (join != null && join.length == 3) {
    if (env.containsKey('CAP_TEST_MUTE')) Cap.wifiListen.volume = 0;
    Cap.wifiListen.connect(join[0], int.parse(join[1]), join[2]);
    final log = env['CAP_TEST_LOG'];
    if (log != null) {
      final f = File(log)..writeAsStringSync('');
      Timer.periodic(const Duration(seconds: 1), (_) {
        final l = Cap.wifiListen;
        f.writeAsStringSync('${DateTime.now().toIso8601String()} state=${l.state.name} '
            'drift=${l.drift.value} title=${l.title} msg=${l.message}\n', mode: FileMode.append);
      });
    }
  }
}
