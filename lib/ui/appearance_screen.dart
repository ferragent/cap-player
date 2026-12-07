import 'dart:io';

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/theme.dart';

/// Telegram-style appearance page: interface colour, background and app icon.
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: Cap.look,
      builder: (context, _, _) {
        final s = Cap.settings;
        final theme = Theme.of(context);
        return Scaffold(
          appBar: AppBar(title: const Text('Appearance')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Center(child: CapLogo(palette: Cap.logoPalette, size: 96)),
              const SizedBox(height: 8),
              Center(child: Text('Cap', style: theme.textTheme.titleLarge)),
              _title(context, 'Interface colour'),
              _paletteGrid(
                context,
                selected: s.themeId,
                onPick: (id) {
                  s.themeId = id;
                  Cap.lookChanged(icon: s.logoId == 'match');
                },
              ),
              if (s.themeId == 'custom') _hueSlider(context),
              _title(context, 'Background'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final b in CapBackground.values)
                  ChoiceChip(
                    avatar: CircleAvatar(backgroundColor: b.scaffold, radius: 8),
                    label: Text(b.label),
                    selected: s.background == b.name,
                    onSelected: (_) {
                      s.background = b.name;
                      Cap.lookChanged();
                    },
                  ),
              ]),
              _title(context, 'App icon'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Same colour as the interface'),
                value: s.logoId == 'match',
                onChanged: (v) {
                  s.logoId = v ? 'match' : (s.themeId == 'custom' ? 'cap' : s.themeId);
                  Cap.lookChanged(icon: true);
                },
              ),
              if (s.logoId != 'match')
                _paletteGrid(
                  context,
                  selected: s.logoId,
                  showCustom: false,
                  onPick: (id) {
                    s.logoId = id;
                    Cap.lookChanged(icon: true);
                  },
                ),
              const SizedBox(height: 8),
              Text(
                Platform.isAndroid
                    ? 'The home-screen icon changes too. Some launchers take a few seconds to show it.'
                    : Platform.isWindows
                        ? 'The window and taskbar icon change too. The desktop shortcut keeps the original icon.'
                        : 'The logo inside the app changes. Changing the home-screen icon is coming later.',
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () {
                    s.themeId = 'cap';
                    s.logoId = 'match';
                    s.background = 'dark';
                    Cap.lookChanged(icon: true);
                  },
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Reset to Cap colours'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _title(BuildContext context, String t) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 10),
        child: Text(t, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: context.accent)),
      );

  Widget _paletteGrid(BuildContext context,
      {required String selected, required ValueChanged<String> onPick, bool showCustom = true}) {
    final items = [...capPalettes, if (showCustom) CapPalette.custom(Cap.settings.customHue)];
    return Wrap(spacing: 12, runSpacing: 12, children: [
      for (final p in items)
        Tooltip(
          message: p.name,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => onPick(p.id),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: selected == p.id ? Colors.white : Colors.transparent, width: 2),
                ),
                child: p.id == 'custom'
                    ? Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(48 * .22),
                          gradient: const SweepGradient(colors: [
                            Colors.red, Colors.yellow, Colors.green, Colors.cyan, Colors.blue, Colors.purple, Colors.red,
                          ]),
                        ),
                        child: const Icon(Icons.colorize, color: Colors.white),
                      )
                    : CapLogo(palette: p, size: 48, glow: false),
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: 64,
                child: Text(p.name, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11)),
              ),
            ]),
          ),
        ),
    ]);
  }

  Widget _hueSlider(BuildContext context) {
    final s = Cap.settings;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(children: [
        const Text('Colour'),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: Colors.transparent,
              inactiveTrackColor: Colors.transparent,
              thumbColor: CapPalette.custom(s.customHue).accent,
            ),
            child: Stack(alignment: Alignment.center, children: [
              Container(
                height: 8,
                margin: const EdgeInsets.symmetric(horizontal: 24),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  gradient: LinearGradient(colors: [
                    for (var h = 0; h <= 360; h += 30) HSLColor.fromAHSL(1, h.toDouble(), .9, .6).toColor(),
                  ]),
                ),
              ),
              Slider(
                value: s.customHue,
                max: 360,
                onChanged: (v) {
                  s.customHue = v;
                  Cap.lookChanged();
                },
                onChangeEnd: (_) => Cap.lookChanged(icon: s.logoId == 'match'),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
