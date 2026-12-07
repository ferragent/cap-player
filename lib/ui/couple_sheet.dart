import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../app.dart';
import 'wifi_screen.dart';
import '../core/cap_engine.dart';

Future<void> showCoupleSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 720),
    // Live sync numbers update 4x a second; keep them out of the Windows
    // accessibility bridge, which crashes on fast updates (see PlayerScreen).
    builder: (_) => ExcludeSemantics(excluding: !(Platform.isAndroid || Platform.isIOS), child: const CoupleSheet()),
  );
}

/// Common Bluetooth latency presets (ms) to start from.
const latencyPresets = {
  'Wired': 0,
  'aptX Low Latency': 40,
  'AirPods / AAC': 150,
  'Bluetooth (SBC)': 220,
  'Cheap BT': 300,
};

class CoupleSheet extends StatefulWidget {
  const CoupleSheet({super.key});

  @override
  State<CoupleSheet> createState() => _CoupleSheetState();
}

class _CoupleSheetState extends State<CoupleSheet> {
  AudioDevice? _pending;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: Cap.engine,
            builder: (context, _) =>
                CapEngine.supportsCoupleModeInApp ? _desktop(context) : _mobile(context),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ desktop
  Widget _desktop(BuildContext context) {
    final e = Cap.engine;
    final devices = e.devices;
    final theme = Theme.of(context);
    final used = {e.mainOutput.device.name, for (final g in e.extras) g.output.device.name};
    final usedKeys = {
      if (e.mainOutput.device.name != 'auto') physicalKey(e.mainOutput.device),
      for (final g in e.extras) physicalKey(g.output.device),
    };
    final free = devices
        .where((d) => d.name != 'auto' && !used.contains(d.name) && !usedKeys.contains(physicalKey(d)))
        .toList()
      ..sort((a, b) => (isCallProfile(a) ? 1 : 0) - (isCallProfile(b) ? 1 : 0));
    // "Add all": one stereo output per physical headset, no call profiles.
    final seen = <String>{};
    final addable = [for (final d in free) if (!isCallProfile(d) && seen.add(physicalKey(d))) d];
    final full = e.extras.length >= CapEngine.maxExtraOutputs;
    final restorable = e.extras.isEmpty &&
        Cap.settings.lastGroup.where((n) => devices.any((d) => d.name == n)).isNotEmpty;
    if (_pending != null && !free.any((d) => d.name == _pending!.name)) _pending = null;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Text(
            e.extras.length > 1
                ? 'Group mode: ${e.listenerCount} headphones'
                : 'Couple & group mode: one movie, many headphones',
            style: theme.textTheme.titleLarge,
          ),
        ),
        if (e.coupleMode)
          OutlinedButton.icon(
            onPressed: e.stopGroup,
            icon: const Icon(Icons.close),
            label: const Text('Stop'),
          ),
      ]),
      const SizedBox(height: 4),
      Text(
        'Pair the headphones in Windows Settings → Bluetooth & devices first, then add '
        'them below (up to ${CapEngine.maxListeners}). Everyone hears the same film in sync.',
        style: const TextStyle(color: Colors.white60),
      ),
      const SizedBox(height: 12),
      const WifiShareCard(),
      const SizedBox(height: 16),
      _outputCard(
        title: 'Headphone 1 (plays with the video)',
        color: _colorFor(0),
        device: e.mainOutput.device,
        devices: devices.where((d) => d.name == 'auto' || d.name == e.mainOutput.device.name || !used.contains(d.name)).toList(),
        onDevice: e.setMainDevice,
        volume: e.mainOutput.volume,
        onVolume: e.setMainVolume,
        latency: e.mainOutput.latencyMs,
        onLatency: e.setMainLatency,
      ),
      for (var i = 0; i < e.extras.length; i++) ...[
        const SizedBox(height: 12),
        _groupCard(e.extras[i], i + 2, devices, used),
      ],
      const SizedBox(height: 12),
      if (!full)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Add headphone ${e.listenerCount + 1}',
                  style: TextStyle(fontWeight: FontWeight.w600, color: _colorFor(e.listenerCount))),
              const SizedBox(height: 8),
              if (free.isEmpty)
                const Text('No more audio devices found. Connect another headphone (or a USB '
                    'Bluetooth dongle), then reopen this panel.', style: TextStyle(color: Colors.white60))
              else
                DropdownButtonFormField<String>(
                  key: ValueKey('add-${e.extras.length}'),
                  initialValue: _pending?.name,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Headphone'),
                  items: [for (final d in free) DropdownMenuItem(value: d.name, child: Text(_label(d), overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => _pending = free.firstWhere((d) => d.name == v)),
                ),
              if (_pending != null && isCallProfile(_pending!))
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text("This is the headset's phone-call mode: mono, low quality and it can "
                      'interrupt the music mode. Pick the "Headphones (…)" entry instead.',
                      style: TextStyle(color: Colors.amber, fontSize: 12)),
                ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: context.accent2),
                  onPressed: _pending == null
                      ? null
                      : () async {
                          final d = _pending!;
                          setState(() => _pending = null);
                          await e.addHeadphone(d);
                        },
                  icon: Icon(e.coupleMode ? Icons.group_add : Icons.favorite),
                  label: Text(e.coupleMode ? 'Add to group' : 'Start couple mode'),
                ),
                if (addable.length > 1)
                  OutlinedButton.icon(
                    onPressed: () async {
                      setState(() => _pending = null);
                      for (final d in addable) {
                        if (e.extras.length >= CapEngine.maxExtraOutputs) break;
                        await e.addHeadphone(d);
                      }
                    },
                    icon: const Icon(Icons.groups),
                    label: Text('Add all ${addable.length}'),
                  ),
                if (restorable)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final n = await e.restoreLastGroup();
                      if (n == 0) e.osd('None of the last group is connected');
                    },
                    icon: const Icon(Icons.history),
                    label: const Text('Restore last group'),
                  ),
              ]),
            ]),
          ),
        )
      else
        Text('The group is full (${CapEngine.maxListeners} headphones).',
            style: const TextStyle(color: Colors.white60)),
      if (e.coupleMode) ...[
        const SizedBox(height: 12),
        ValueListenableBuilder<int>(
          valueListenable: e.driftMs,
          builder: (_, d, _) => Text(
            'Sync: ${d.abs() <= 30 ? 'all locked' : 'correcting'} (worst ${d >= 0 ? '+' : ''}$d ms)',
            style: TextStyle(color: d.abs() <= 30 ? Colors.greenAccent : Colors.amber),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Fine-tuning: if someone hears the sound later than the others, raise the latency of '
          'that headphone until everyone hears it at the same moment. Cap remembers it for '
          'that headphone. Use J / K to shift all of them against the picture.',
          style: TextStyle(color: Colors.white60, fontSize: 13),
        ),
      ],
      if (e.extras.length >= 2) ...[
        const SizedBox(height: 8),
        const Text(
          'Tip: one Bluetooth adapter usually streams to 2–3 headphones smoothly. If sound '
          'stutters with more, plug in a USB Bluetooth dongle and pair some headphones to it, '
          'or use wired/USB headphones for a few people.',
          style: TextStyle(color: Colors.amberAccent, fontSize: 13),
        ),
      ],
    ]);
  }

  static const _palette = [Colors.lightBlueAccent, Colors.greenAccent,
    Colors.purpleAccent, Colors.amberAccent, Colors.tealAccent, Colors.redAccent];
  Color _colorFor(int i) => switch (i) {
        0 => context.accent,
        1 => context.accent2,
        _ => _palette[(i - 2) % _palette.length],
      };

  Widget _groupCard(GroupOutput g, int number, List<AudioDevice> devices, Set<String> used) {
    final e = Cap.engine;
    return Stack(children: [
      _outputCard(
        title: 'Headphone $number',
        color: _colorFor(number - 1),
        device: g.output.device,
        devices: devices
            .where((d) => d.name != 'auto' && (d.name == g.output.device.name || !used.contains(d.name)))
            .toList(),
        onDevice: (d) => e.setHeadphoneDevice(g, d),
        volume: g.output.volume,
        onVolume: (v) => e.setHeadphoneVolume(g, v),
        latency: g.output.latencyMs,
        onLatency: (ms) => e.setHeadphoneLatency(g, ms),
        status: ValueListenableBuilder<int>(
          valueListenable: g.drift,
          builder: (_, d, _) => Text(
            d.abs() <= 30 ? '● in sync' : '● ${d >= 0 ? '+' : ''}$d ms',
            style: TextStyle(fontSize: 12, color: d.abs() <= 30 ? Colors.greenAccent : Colors.amber),
          ),
        ),
      ),
      Positioned(
        top: 6,
        right: 6,
        child: IconButton(
          tooltip: 'Remove headphone $number',
          icon: const Icon(Icons.close, size: 20),
          onPressed: () => e.removeHeadphone(g),
        ),
      ),
    ]);
  }

  Widget _outputCard({
    required String title,
    required Color color,
    required AudioDevice device,
    required List<AudioDevice> devices,
    required Future<void> Function(AudioDevice) onDevice,
    required double volume,
    required Future<void> Function(double) onVolume,
    required int latency,
    required Future<void> Function(int) onLatency,
    Widget? status,
  }) {
    final names = devices.map((d) => d.name).toSet();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(title, style: TextStyle(fontWeight: FontWeight.w600, color: color)),
            if (status != null) ...[const SizedBox(width: 10), status],
          ]),
          DropdownButtonFormField<String>(
            key: ValueKey('dev-$title-${device.name}'),
            initialValue: names.contains(device.name) ? device.name : null,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Output device'),
            items: [for (final d in devices) DropdownMenuItem(value: d.name, child: Text(_label(d), overflow: TextOverflow.ellipsis))],
            onChanged: (v) => onDevice(devices.firstWhere((d) => d.name == v)),
          ),
          const SizedBox(height: 8),
          Row(children: [
            const SizedBox(width: 90, child: Text('Volume')),
            Expanded(
              child: Slider(
                value: volume.clamp(0, Cap.settings.maxVolume),
                max: Cap.settings.maxVolume,
                divisions: 40,
                activeColor: color,
                label: '${volume.round()}%',
                onChanged: onVolume,
              ),
            ),
            SizedBox(width: 48, child: Text('${volume.round()}%')),
          ]),
          Row(children: [
            const SizedBox(width: 90, child: Text('Latency')),
            Expanded(
              child: Slider(
                value: latency.toDouble().clamp(0, 500),
                max: 500,
                divisions: 100,
                activeColor: color,
                label: '$latency ms',
                onChanged: (v) => onLatency(v.round()),
              ),
            ),
            SizedBox(width: 60, child: Text('$latency ms')),
          ]),
          Wrap(spacing: 6, children: [
            for (final p in latencyPresets.entries)
              ActionChip(label: Text(p.key, style: const TextStyle(fontSize: 12)), onPressed: () => onLatency(p.value)),
          ]),
        ]),
      ),
    );
  }

  String _label(AudioDevice d) => d.name == 'auto'
      ? 'System default'
      : '${d.description.isNotEmpty ? d.description : d.name}${isCallProfile(d) ? '  · call quality' : ''}';

  // ------------------------------------------------------------- mobile
  Widget _mobile(BuildContext context) {
    final theme = Theme.of(context);
    final e = Cap.engine;
    final steps = Platform.isIOS
        ? const [
            ('iPhone / iPad: Share Audio', 'Works with AirPods and Beats. Connect your AirPods, bring the second pair close, open Control Center → tap the AirPlay icon on the music card → "Share Audio". Cap then plays to both.'),
          ]
        : const [
            ('Samsung Galaxy: Dual Audio', 'Connect both headphones. Swipe down → Media output (or the Bluetooth device list) → tick both headphones. Cap plays to both.'),
            ('Android 16+ with LE Audio: Audio sharing', 'On phones and earbuds that support Bluetooth LE Audio (Auracast), open Settings → Connected devices → Audio sharing and add the second headphone.'),
            ('Groups of 3 or more: Auracast broadcast', 'Phones with Auracast (e.g. recent Samsung Galaxy and Pixel) can broadcast to any number of Auracast headphones. Start the broadcast in Settings → Connected devices → Audio sharing / Auracast, and each person joins it from their headphones or their own phone.'),
            ('Other Android phones', 'Most phones can only stream to one Bluetooth headphone at a time. Use a Bluetooth splitter / transmitter , or run Cap on a Windows laptop, where group mode (up to 8 headphones) is built in.'),
          ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Couple & group mode on your phone', style: theme.textTheme.titleLarge),
      const SizedBox(height: 8),
      const WifiShareCard(),
      const SizedBox(height: 12),
      Text('Or: two headphones on this phone', style: theme.textTheme.titleMedium),
      const SizedBox(height: 4),
      const Text(
        'On phones, sending sound to several Bluetooth headphones is done by the system '
        'itself, so no app can do it alone. Here is how to switch it on:',
        style: TextStyle(color: Colors.white70),
      ),
      const SizedBox(height: 12),
      for (final s in steps)
        Card(
          child: ListTile(
            leading: Icon(Icons.headphones, color: context.accent2),
            title: Text(s.$1),
            subtitle: Text(s.$2),
          ),
        ),
      const SizedBox(height: 12),
      Text('Bluetooth lip-sync', style: theme.textTheme.titleMedium),
      Row(children: [
        Expanded(
          child: Slider(
            value: e.mainOutput.latencyMs.toDouble().clamp(0, 500),
            max: 500,
            divisions: 100,
            label: '${e.mainOutput.latencyMs} ms',
            onChanged: (v) => e.setMainLatency(v.round()),
          ),
        ),
        Text('${e.mainOutput.latencyMs} ms'),
      ]),
      const Text('If voices come after the lips move, raise this.',
          style: TextStyle(color: Colors.white60, fontSize: 13)),
    ]);
  }
}
