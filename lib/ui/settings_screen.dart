import 'dart:io';

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/languages.dart';
import '../providers/translation_providers.dart';
import '../core/theme.dart';
import 'actions.dart';
import 'appearance_screen.dart';
import 'services_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Cap.settings;
    final desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    return Scaffold(
      appBar: AppBar(title: const Text('Preferences')),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _section(context, 'Colours'),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final pal in [...capPalettes, CapPalette.custom(s.customHue)])
                Tooltip(
                  message: pal.name,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () {
                      s.themeId = pal.id;
                      Cap.lookChanged(icon: s.logoId == 'match');
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(colors: pal.gradient),
                        border: Border.all(
                            color: Cap.palette.id == pal.id ? Colors.white : Colors.transparent, width: 2.5),
                      ),
                      child: Cap.palette.id == pal.id ? const Icon(Icons.check, size: 20) : null,
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                leading: CapLogo(palette: Cap.logoPalette, size: 40, glow: false),
                title: const Text('More: custom colour, background & app icon'),
                subtitle: Text('${Cap.palette.name} · ${Cap.background.label}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AppearanceScreen())),
              ),
            ),
            _section(context, 'Online services'),
            Card(
              child: ListTile(
                leading: Icon(Icons.cloud_outlined, color: context.accent),
                title: const Text('Subtitles, translation, speech-to-text'),
                subtitle: Text('Translation: ${translationProviderById(s.translationProvider).name}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ServicesScreen())),
              ),
            ),
            DropdownButtonFormField<String>(
              initialValue: s.targetLanguage,
              decoration: const InputDecoration(labelText: 'My language (translate subtitles into)'),
              items: [for (final l in languages) DropdownMenuItem(value: l.code, child: Text(l.label))],
              onChanged: (v) => s.targetLanguage = v!,
            ),
            _section(context, 'Mouse'),
            DropdownButtonFormField<String>(
              initialValue: s.leftClickAction,
              decoration: const InputDecoration(
                labelText: 'Left click on the video',
                helperText: 'Right click always opens the options menu, like VLC.',
              ),
              items: const [
                DropdownMenuItem(value: 'menu', child: Text('Show options menu')),
                DropdownMenuItem(value: 'playpause', child: Text('Play / pause')),
                DropdownMenuItem(value: 'none', child: Text('Do nothing')),
              ],
              onChanged: (v) => s.leftClickAction = v!,
            ),
            _section(context, 'Privacy'),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(s.secretsProtected ? Icons.lock_outline : Icons.lock_open, color: context.accent),
              title: Text(s.secretsProtected
                  ? 'API keys are stored in the protected system keystore'
                  : 'API keys are stored in the app settings file'),
              subtitle: const Text('No analytics or tracking. Online features send data only to the service you pick.'),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.key_off),
                label: const Text('Forget all API keys'),
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('Forget all API keys?'),
                      content: const Text('Every saved key and password is deleted from this device. '
                          'Online services that need a key stop working until you enter it again.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Forget')),
                      ],
                    ),
                  );
                  if (ok == true) {
                    await s.forgetAllSecrets();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('All API keys deleted')));
                    }
                  }
                },
              ),
            ),
            _section(context, 'Playback'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.resumePlayback,
              onChanged: (v) => s.resumePlayback = v,
              title: const Text('Resume where I left off'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.reopenLast,
              onChanged: (v) => s.reopenLast = v,
              title: const Text('Reopen my last video when Cap starts'),
              subtitle: const Text('Like VLC: opens paused where you stopped'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.incognito,
              onChanged: (v) => s.incognito = v,
              title: const Text('Incognito mode'),
              subtitle: const Text('Do not remember anything played: no history, resume or reopen'),
            ),
            if (!desktop)
              DropdownButtonFormField<String>(
                initialValue: s.orientation,
                decoration: const InputDecoration(labelText: 'Screen rotation in the player'),
                items: [
                  for (final m in orientationModes) DropdownMenuItem(value: m, child: Text(orientationLabel(m))),
                ],
                onChanged: (v) => s.orientation = v!,
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Maximum volume'),
              subtitle: Slider(
                value: s.maxVolume,
                min: 100,
                max: 200,
                divisions: 4,
                label: '${s.maxVolume.round()}%',
                onChanged: (v) => s.maxVolume = v,
              ),
              trailing: Text('${s.maxVolume.round()}%'),
            ),
            if (desktop) ...[
              _section(context, 'Tools'),
              _Field(
                label: 'ffmpeg path',
                value: s.ffmpegPath,
                help: 'Used to read subtitles inside videos and for speech translation. '
                    'Leave empty if ffmpeg is on PATH (winget install ffmpeg).',
                onChanged: (v) => s.ffmpegPath = v,
              ),
            ],
            const SizedBox(height: 24),
            const Text('Keys are stored only on this device and sent only to the service they belong to.',
                style: TextStyle(color: Colors.white54)),
          ],
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String t) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 4),
        child: Text(t, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: context.accent)),
      );
}

class _Field extends StatefulWidget {
  const _Field({required this.label, required this.value, required this.onChanged, this.help});

  final String label, value;
  final String? help;
  final ValueChanged<String> onChanged;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  late final _c = TextEditingController(text: widget.value);

  @override
  Widget build(BuildContext context) => TextField(
        controller: _c,
        decoration: InputDecoration(labelText: widget.label, helperText: widget.help, helperMaxLines: 3),
        onChanged: widget.onChanged,
      );
}
