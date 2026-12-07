import 'package:flutter/material.dart';

import '../app.dart';
import '../core/cap_engine.dart';

Future<void> showEffectsSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 760),
      builder: (_) => const EffectsSheet(),
    );

const _eqPresets = <String, List<double>>{
  'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'Movie': [3, 2, 0, -1, 0, 2, 3, 3, 2, 1],
  'Bass boost': [7, 6, 4, 2, 0, 0, 0, 0, 0, 0],
  'Vocal': [-2, -1, 0, 2, 4, 4, 3, 1, 0, -1],
  'Rock': [5, 3, -2, -3, -1, 2, 4, 5, 5, 5],
  'Soft': [0, 0, 0, 0, 0, 0, -2, -3, -4, -5],
};

class EffectsSheet extends StatelessWidget {
  const EffectsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final e = Cap.engine;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: ListenableBuilder(
          listenable: e,
          builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Audio effects', style: Theme.of(context).textTheme.titleLarge),
            SwitchListTile(
              value: e.nightMode,
              onChanged: (_) => e.toggleNightMode(),
              title: const Text('Night mode (W)'),
              subtitle: const Text('Evens out loud explosions and quiet dialogue'),
            ),
            SwitchListTile(
              value: e.dialogueBoost,
              onChanged: (_) => e.toggleDialogueBoost(),
              title: const Text('Dialogue boost (Q)'),
              subtitle: const Text('Makes voices clearer over music and effects'),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 6, children: [
              for (final p in _eqPresets.entries)
                ActionChip(
                  label: Text(p.key),
                  onPressed: () async {
                    for (var i = 0; i < p.value.length; i++) {
                      e.eqGains[i] = p.value[i];
                    }
                    await e.setEqGain(0, p.value[0]);
                  },
                ),
            ]),
            SizedBox(
              height: 200,
              child: Row(children: [
                for (var i = 0; i < CapEngine.eqBands.length; i++)
                  Expanded(
                    child: Column(children: [
                      Expanded(
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: Slider(
                            value: e.eqGains[i],
                            min: -12,
                            max: 12,
                            divisions: 48,
                            label: '${e.eqGains[i].toStringAsFixed(1)} dB',
                            onChanged: (v) => e.setEqGain(i, v),
                          ),
                        ),
                      ),
                      Text(_hz(CapEngine.eqBands[i]), style: const TextStyle(fontSize: 11)),
                    ]),
                  ),
              ]),
            ),
            const Divider(height: 32),
            Text('Video', style: Theme.of(context).textTheme.titleLarge),
            for (final k in e.videoEq.keys)
              Row(children: [
                SizedBox(width: 100, child: Text(k[0].toUpperCase() + k.substring(1))),
                Expanded(
                  child: Slider(
                    value: e.videoEq[k]!.toDouble(),
                    min: -100,
                    max: 100,
                    divisions: 40,
                    label: '${e.videoEq[k]}',
                    onChanged: (v) => e.setVideoEq(k, v.round()),
                  ),
                ),
              ]),
            Wrap(spacing: 8, children: [
              OutlinedButton(onPressed: e.cycleAspectRatio, child: const Text('Aspect ratio (A)')),
              OutlinedButton(onPressed: e.cycleZoom, child: const Text('Zoom (Z)')),
              OutlinedButton(onPressed: e.rotate, child: const Text('Rotate (Ctrl+R)')),
              OutlinedButton(
                  onPressed: e.toggleDeinterlace,
                  child: Text('Deinterlace: ${e.deinterlace ? 'on' : 'off'}')),
              TextButton(
                onPressed: () {
                  for (final k in e.videoEq.keys.toList()) {
                    e.setVideoEq(k, 0);
                  }
                },
                child: const Text('Reset video'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  static String _hz(int f) => f >= 1000 ? '${f ~/ 1000}k' : '$f';
}
