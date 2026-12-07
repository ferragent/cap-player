import 'package:flutter/material.dart';

import '../core/shortcuts.dart';

Future<void> showHelpDialog(BuildContext context) => showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (c) {
        // One row per action label (some actions have several keys).
        final rows = <String, List<String>>{};
        for (final b in defaultBindings) {
          rows.putIfAbsent(b.label, () => []).add(b.keys);
        }
        return AlertDialog(
          title: const Text('Keyboard shortcuts'),
          content: SizedBox(
            width: 560,
            height: 520,
            child: ListView(children: [
              for (final r in rows.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: Text(r.key)),
                    Wrap(spacing: 4, runSpacing: 4, children: [
                      for (final k in r.value.toSet())
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.white30),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(k, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                        ),
                    ]),
                  ]),
                ),
              const Divider(),
              const Text('Mouse: click = play/pause, double-click = fullscreen, wheel = volume.\n'
                  'Touch: tap = show controls, double-tap left/right = ∓10 s, '
                  'swipe up/down = volume, swipe sideways = seek.',
                  style: TextStyle(color: Colors.white60)),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
        );
      },
    );
