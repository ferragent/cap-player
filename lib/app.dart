import 'dart:io';

import 'package:flutter/material.dart';

import 'core/cap_engine.dart';
import 'core/settings.dart';
import 'core/theme.dart';
import 'services/app_icon.dart';
import 'services/live_translator.dart';
import 'services/media_library.dart';
import 'services/wifi_share.dart';
import 'ui/player_screen.dart';

/// App-wide singletons. Kept global on purpose: media_kit's fullscreen view
/// is a separate route, and it needs the same engine.
class Cap {
  static late final CapSettings settings;
  static late final CapEngine engine;
  static late final LiveTranslator translator;
  static late final MediaLibrary library;
  static late final WifiShareHost wifiHost;
  static late final WifiListenSession wifiListen;

  /// Bumped whenever the look (theme, background, logo) changes.
  static final ValueNotifier<int> look = ValueNotifier(0);

  static CapPalette get palette =>
      paletteById(settings.themeId, customHue: settings.customHue);

  /// The logo colours: the interface theme unless a separate one is chosen.
  static CapPalette get logoPalette => settings.logoId == 'match'
      ? palette
      : paletteById(settings.logoId, customHue: settings.customHue);

  static CapBackground get background => CapBackground.byName(settings.background);

  /// Call after changing any appearance setting.
  static void lookChanged({bool icon = false}) {
    look.value++;
    if (icon) AppIcon.apply(logoPalette);
  }

  static Future<void> init() async {
    settings = await CapSettings.load();
    engine = CapEngine(settings);
    translator = LiveTranslator(engine, settings);
    library = MediaLibrary(settings);
    wifiHost = WifiShareHost(EngineShareSource(engine));
    wifiListen = WifiListenSession(settings);
  }
}

/// Theme colours for widgets: `context.accent` (main) and `context.accent2`.
extension CapColors on BuildContext {
  Color get accent => Theme.of(this).colorScheme.primary;
  Color get accent2 => Theme.of(this).colorScheme.secondary;
}

class CapApp extends StatelessWidget {
  const CapApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: Cap.look,
      builder: (context, _, _) => MaterialApp(
        title: 'Cap',
        debugShowCheckedModeBanner: false,
        theme: buildCapTheme(Cap.palette, Cap.background),
        home: const PlayerScreen(),
        // Windows: while a video is open (player, fullscreen, panels) the
        // screen changes many times a second, and Flutter's Windows
        // accessibility bridge crashes on such updates (flutter_windows.dll
        // access violation after "Failed to update ui::AXTree"). Keep the
        // app out of the accessibility tree during playback there.
        builder: Platform.isWindows
            ? (context, child) => ListenableBuilder(
                  listenable: Cap.engine,
                  builder: (_, _) => ExcludeSemantics(excluding: Cap.engine.hasMedia, child: child),
                )
            : null,
      ),
    );
  }
}
