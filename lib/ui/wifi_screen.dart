import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app.dart';
import '../services/wifi_share.dart';

/// Listener side of "Join over Wi-Fi": find a Cap that is sharing, enter its
/// code, then hear (and optionally watch) its film in sync.
class WifiListenScreen extends StatefulWidget {
  const WifiListenScreen({super.key});

  @override
  State<WifiListenScreen> createState() => _WifiListenScreenState();
}

class _WifiListenScreenState extends State<WifiListenScreen> {
  WifiListenSession get s => Cap.wifiListen;

  @override
  void initState() {
    super.initState();
    // A phone that is sharing doesn't need to look for others.
    s.startDiscovery(scan: !Cap.wifiHost.active);
  }

  @override
  void dispose() {
    s.stopDiscovery();
    super.dispose();
  }

  Future<void> _join(String host, int port, String name) async {
    final pin = await _askCode(context, name);
    if (pin == null) return;
    await s.connect(host, port, pin);
  }

  Future<void> _scan() async {
    final link = await Navigator.push<({String ip, int port, String pin, String name})>(
      context,
      MaterialPageRoute(builder: (_) => const _QrScanScreen()),
    );
    if (link != null) await s.connect(link.ip, link.port, link.pin);
  }

  Future<void> _manual() async {
    final addr = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Enter address'),
        content: TextField(
          controller: addr,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: '192.168.1.5',
            helperText: 'The IP shown on the other device under "Share over Wi-Fi"',
          ),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, addr.text), child: const Text('Next')),
        ],
      ),
    );
    if (r == null) return;
    final m = RegExp(r'^\s*(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\s*(?::\s*(\d{1,5}))?\s*$').firstMatch(r);
    if (m == null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Type it like 192.168.1.5')));
      }
      return;
    }
    final ip = m.group(1)!;
    final port = m.group(2) == null ? controlPortDefault : int.parse(m.group(2)!);
    await _join(ip, port, ip);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final listening = s.state == ListenState.listening || s.state == ListenState.reconnecting;
        return Scaffold(
          appBar: AppBar(
            title: Text(listening ? 'Listening' : 'Share & join over Wi-Fi'),
            actions: [
              if (listening)
                TextButton.icon(
                  onPressed: s.leave,
                  icon: const Icon(Icons.logout),
                  label: const Text('Leave'),
                ),
            ],
          ),
          body: SafeArea(child: listening ? _listening(context) : _find(context)),
        );
      },
    );
  }

  // ------------------------------------------------------------ finding
  Widget _find(BuildContext context) {
    final hosts = s.hosts.values.toList();
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Share from this device', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 6),
      const WifiShareCard(),
      const SizedBox(height: 20),
      Text('Join another device', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 6),
      const Text(
        'Watch or listen to the film playing on another phone or PC, with your own headphones, '
        'perfectly in sync. Both devices must be on the same Wi-Fi or hotspot.',
        style: TextStyle(color: Colors.white70),
      ),
      const SizedBox(height: 8),
      const Text(
        'On the other device: Wi-Fi button (or headphones button in the player) → "Share over Wi-Fi", then play the film.',
        style: TextStyle(color: Colors.white54),
      ),
      if (Platform.isAndroid || Platform.isIOS) ...[
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _scan,
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Scan QR code to join'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Text('Point the camera at the QR code on the sharing phone. No typing needed.',
              style: TextStyle(color: Colors.white54, fontSize: 12)),
        ),
      ],
      if (s.state == ListenState.failed && s.message != null)
        Card(
          color: Colors.red.withValues(alpha: .15),
          child: ListTile(leading: const Icon(Icons.error_outline), title: Text(s.message!)),
        ),
      if (s.state == ListenState.connecting) const LinearProgressIndicator(),
      const SizedBox(height: 16),
      Row(children: [
        Text('Sharing nearby', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(width: 12),
        if (s.scanning) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
        const Spacer(),
        TextButton.icon(
          onPressed: s.scanning ? null : s.scanNetwork,
          icon: const Icon(Icons.refresh),
          label: const Text('Scan again'),
        ),
      ]),
      if (hosts.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            s.scanning
                ? 'Searching this Wi-Fi for phones that are sharing…'
                : 'No phone found. On the other phone, switch on "Share over Wi-Fi", and check both are '
                    "on the same Wi-Fi (or one is the other's hotspot). Or type its IP below.",
            style: const TextStyle(color: Colors.white54),
          ),
        ),
      for (final h in hosts)
        Card(
          child: ListTile(
            leading: Icon(Icons.cast_connected, color: context.accent),
            title: Text(h.name),
            subtitle: Text(h.title.isEmpty ? h.address : h.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _join(h.address, h.port, h.name),
          ),
        ),
      const SizedBox(height: 8),
      OutlinedButton.icon(onPressed: _manual, icon: const Icon(Icons.keyboard), label: const Text('Type IP address')),
    ]);
  }

  // ---------------------------------------------------------- listening
  Widget _listening(BuildContext context) {
    final video = s.video;
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (s.withVideo && video != null)
        AspectRatio(
          aspectRatio: 16 / 9,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Video(controller: video, controls: NoVideoControls),
          ),
        )
      else
        Icon(Icons.headphones, size: 96, color: context.accent),
      const SizedBox(height: 12),
      Text(!s.hostHasFilm ? 'Connected. Start a film on ${s.hostName}.' : s.title,
          textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
      Text('from ${s.hostName}${s.hostHasFilm && !s.hostPlaying ? ' · paused' : ''}',
          textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
      const SizedBox(height: 8),
      ValueListenableBuilder<int>(
        valueListenable: s.drift,
        builder: (_, d, _) => Text(
          !s.hostHasFilm ? '' : (d.abs() <= 40 ? 'In sync' : 'Syncing… ${d > 0 ? '+' : ''}$d ms'),
          textAlign: TextAlign.center,
          style: TextStyle(color: d.abs() <= 40 ? Colors.greenAccent : Colors.amberAccent),
        ),
      ),
      if (s.message != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(s.message!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.amberAccent)),
        ),
      const SizedBox(height: 16),
      SwitchListTile(
        secondary: const Icon(Icons.ondemand_video),
        title: const Text('Show the video here too'),
        subtitle: const Text('Off = sound only (saves battery)'),
        value: s.withVideo,
        onChanged: s.setWithVideo,
      ),
      ListTile(
        leading: const Icon(Icons.volume_up),
        title: Slider(
          value: s.volume.clamp(0, 200),
          max: 200,
          divisions: 40,
          label: '${s.volume.round()}%',
          onChanged: s.setVolume,
        ),
        trailing: Text('${s.volume.round()}%'),
      ),
      ListTile(
        leading: const Icon(Icons.timer_outlined),
        title: const Text('Lip-sync with the other device'),
        subtitle: Slider(
          value: s.lipSync.toDouble().clamp(-500, 500),
          min: -500,
          max: 500,
          divisions: 100,
          label: '${s.lipSync} ms',
          onChanged: (v) => s.setLipSync(v.round()),
        ),
        trailing: Text('${s.lipSync} ms'),
      ),
      const Text(
        'If your sound is behind the other person\'s, slide lip-sync right; if it is ahead, slide left.',
        style: TextStyle(color: Colors.white54, fontSize: 12),
      ),
    ]);
  }
}

Future<String?> _askCode(BuildContext context, String name) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Join $name'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        keyboardType: TextInputType.number,
        maxLength: 4,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 28, letterSpacing: 12),
        decoration: const InputDecoration(helperText: 'The 4-digit code shown on the other device'),
        onSubmitted: (v) => Navigator.pop(c, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Join')),
      ],
    ),
  );
}

/// Host side, shown in the Couple / group panel.
class WifiShareCard extends StatelessWidget {
  const WifiShareCard({super.key});

  @override
  Widget build(BuildContext context) {
    final h = Cap.wifiHost;
    return ListenableBuilder(
      listenable: h,
      builder: (context, _) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(Icons.wifi_tethering, color: context.accent),
              title: const Text('Share over Wi-Fi'),
              subtitle: const Text('Other phones with Cap join with their own headphones and can watch too. '
                  'No extra hardware needed.'),
              value: h.active,
              onChanged: (on) => on ? h.start() : h.stop(),
            ),
            if (h.error != null) Text(h.error!, style: const TextStyle(color: Colors.redAccent)),
            if (h.active) ...[
              const Divider(),
              if (h.joinLink != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                        child: QrImageView(data: h.joinLink!, size: 200, backgroundColor: Colors.white),
                      ),
                      const SizedBox(height: 6),
                      const Text('On the other phone: Wi-Fi button → Scan QR code to join',
                          textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
                    ]),
                  ),
                ),
              Row(children: [
                const Text('Code  '),
                SelectableText(h.pin,
                    style: TextStyle(fontSize: 30, letterSpacing: 8, fontWeight: FontWeight.w700, color: context.accent)),
              ]),
              const Text('On the other phone: Cap home → Wi-Fi button → pick this device → enter the code.',
                  style: TextStyle(color: Colors.white60)),
              if (h.addresses.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    const Text('IP  '),
                    Expanded(
                      child: SelectableText(
                        h.addresses
                            .map((a) => h.controlPort == controlPortDefault ? a : '$a:${h.controlPort}')
                            .join('  or  '),
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ]),
                )
              else
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text("Not connected to Wi-Fi. Join a Wi-Fi or turn on this phone's hotspot.",
                      style: TextStyle(color: Colors.amberAccent)),
                ),
              const Text("If the other phone doesn't list this one, it can type this IP.",
                  style: TextStyle(color: Colors.white54, fontSize: 12)),
              const SizedBox(height: 8),
              if (h.listeners.isEmpty)
                const Text('No one has joined yet.', style: TextStyle(color: Colors.white54))
              else
                for (final l in h.listeners)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.headphones),
                    title: Text(l.name),
                    subtitle: Text(l.address),
                    trailing: Text(l.driftMs.abs() <= 40 ? 'in sync' : '${l.driftMs} ms',
                        style: TextStyle(color: l.driftMs.abs() <= 40 ? Colors.greenAccent : Colors.amberAccent)),
                  ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Camera view that waits for a Cap QR code and returns what it holds.
class _QrScanScreen extends StatefulWidget {
  const _QrScanScreen();

  @override
  State<_QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<_QrScanScreen> {
  final _ctrl = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;
  String? _hint;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture c) {
    if (_done) return;
    for (final b in c.barcodes) {
      final link = parseJoinLink(b.rawValue);
      if (link != null) {
        _done = true;
        Navigator.pop(context, link);
        return;
      }
    }
    setState(() => _hint = 'That is not a Cap code. Scan the QR code under "Share over Wi-Fi".');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan QR code')),
      body: Stack(children: [
        MobileScanner(
          controller: _ctrl,
          onDetect: _onDetect,
          errorBuilder: (context, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                error.errorCode == MobileScannerErrorCode.permissionDenied
                    ? 'Allow camera access for Cap in your phone settings to scan the code.'
                    : 'The camera could not start (${error.errorCode.name}).',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
        Center(
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(
              border: Border.all(color: context.accent, width: 3),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 32,
          child: Text(
            _hint ?? 'Point at the QR code on the sharing phone',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, shadows: [Shadow(blurRadius: 6)]),
          ),
        ),
      ]),
    );
  }
}
