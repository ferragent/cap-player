/// "Join over Wi-Fi": other phones (or PCs) running Cap listen to the film
/// playing here, each with their own headphones, in sync.
///
/// How it works
/// - The host (the device showing the film) shares on the local network:
///   - a control socket on port [controlPortDefault] (one JSON object per
///     line), protected by a 4-digit code;
///   - a small HTTP server that serves the film file (with Range support), so
///     the listener's player can stream and seek it. Web streams are not
///     re-served: the listener opens the same web address itself;
///   - a UDP beacon every second, so listeners can find it.
/// - Finding hosts: listeners hear the beacon and, because many routers and
///   phones drop broadcasts, also scan their own Wi-Fi network for Cap's
///   port. Typing just the other phone's IP address works too.
/// - The listener plays the file and asks for the host's position about
///   2.5 times a second. It corrects small drift by changing speed very
///   slightly, and larger drift by seeking (the same method as group mode).
///
/// Security: sharing is off until the user turns it on. Nothing is reachable
/// without the code, wrong codes are rate-limited, only the film currently
/// playing is served, and everything stops when sharing is turned off.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/cap_engine.dart';
import '../core/settings.dart';

/// Fixed ports, so the other phone can find Cap by scanning, and people only
/// need to type an IP address. If one is busy, a random port is used.
const controlPortDefault = 47810;
const mediaPortDefault = 47812;
const beaconPort = 47811;
const _protocol = 1;

/// Random id of this running Cap, so it can ignore itself when it shares and
/// looks for other devices at the same time.
final _instanceId = List.generate(12, (_) => Random.secure().nextInt(16).toRadixString(16)).join();

String get deviceLabel {
  final h = Platform.localHostname;
  if (Platform.isAndroid) return 'Android phone${h.isEmpty || h == 'localhost' ? '' : ' ($h)'}';
  if (Platform.isIOS) return 'iPhone';
  return h.isEmpty ? 'Computer' : h;
}

/// The local IPv4 addresses (Wi-Fi / hotspot) people can type on the other phone.
Future<List<String>> localAddresses() async {
  try {
    final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final out = <String>[];
    for (final i in list) {
      final name = i.name.toLowerCase();
      // Skip mobile data and VPN interfaces: they can't reach the other phone.
      if (name.startsWith('rmnet') || name.startsWith('ccmni') || name.startsWith('tun')) continue;
      for (final a in i.addresses) {
        if (!a.isLoopback && !a.isLinkLocal) out.add(a.address);
      }
    }
    // Typical home Wi-Fi / hotspot ranges first.
    int rank(String a) => a.startsWith('192.168.') ? 0 : (a.startsWith('10.') || a.startsWith('172.') ? 1 : 2);
    out.sort((a, b) => rank(a) - rank(b));
    return out;
  } catch (_) {
    return const [];
  }
}

/// Android: while sharing or listening, run a media-playback service that
/// keeps Cap alive with the screen off (otherwise Android freezes it and the
/// connection keeps dropping), with CPU and Wi-Fi awake. Sharing and
/// listening can be on together, so each one holds its own reason.
final _awake = <String>{};

Future<void> _stayAwake(String why, bool on) async {
  final before = _awake.isNotEmpty;
  on ? _awake.add(why) : _awake.remove(why);
  if (!on && !before) return;
  final sharing = _awake.contains('share');
  try {
    await const MethodChannel('cap/net').invokeMethod<void>('awake', {
      'on': _awake.isNotEmpty,
      'screen': sharing, // the sharing phone shows the film: keep its screen on
      'text': sharing ? 'Sharing a film over Wi-Fi' : 'Playing a film from another phone',
    });
  } catch (_) {}
}

// ==========================================================================
// Host
// ==========================================================================

class WifiListener {
  WifiListener(this.name, this.address);
  final String name;
  final String address;
  int driftMs = 0;
  DateTime lastSeen = DateTime.now();
  bool get gone => DateTime.now().difference(lastSeen) > const Duration(seconds: 15);
}

/// What the host shares: the film playing in Cap (see [EngineShareSource]).
abstract class ShareSource {
  String? get currentUri;
  Future<Duration> precisePosition();
  bool get playing;
  bool get buffering;
  double get rate;
  String get audioTrackId;
}

class EngineShareSource implements ShareSource {
  EngineShareSource(this.e);
  final CapEngine e;
  @override
  String? get currentUri => e.currentUri;
  @override
  Future<Duration> precisePosition() => e.hasMedia ? e.precisePosition() : Future.value(Duration.zero);
  @override
  bool get playing => e.main.state.playing;
  @override
  bool get buffering => e.main.state.buffering;
  @override
  double get rate => e.rate;
  @override
  String get audioTrackId => e.main.state.track.audio.id;
}

class WifiShareHost extends ChangeNotifier {
  WifiShareHost(this.engine);
  final ShareSource engine;

  bool get active => _control != null;
  String pin = '';
  List<String> addresses = const [];
  int get controlPort => _control?.port ?? 0;
  final listeners = <WifiListener>[];
  String? error;

  ServerSocket? _control;
  HttpServer? _media;
  RawDatagramSocket? _beacon;
  Timer? _beaconTimer, _cleanup, _posTimer;
  final _tokens = <String>{};

  /// Tokens of listeners that dropped off recently: their film stream keeps
  /// working for a minute so a Wi-Fi hiccup doesn't stop playback.
  final _grace = <String, Timer>{};
  final _sockets = <Socket>{};
  final _failures = <String, (int, DateTime)>{};
  int _totalFailures = 0;
  final _rand = Random.secure();

  // The position is sampled in the background, so a listener's question is
  // answered at once (never waiting on the player). It is projected forward
  // by the time since it was sampled.
  final _clock = Stopwatch()..start();
  double _posMs = 0;
  int _posAtUs = 0;
  bool _sampling = false;

  double get _positionNow {
    final playing = engine.playing && !engine.buffering;
    final elapsed = (_clock.elapsedMicroseconds - _posAtUs) / 1000.0;
    return _posMs + (playing ? elapsed * engine.rate : 0);
  }

  Future<void> _samplePosition() async {
    if (_sampling) return;
    _sampling = true;
    try {
      final before = _clock.elapsedMicroseconds;
      final d = await engine.precisePosition().timeout(const Duration(milliseconds: 300));
      // Take the middle of the call as the sampling moment.
      _posAtUs = (before + _clock.elapsedMicroseconds) ~/ 2;
      _posMs = d.inMicroseconds / 1000.0;
    } catch (_) {
      // Keep projecting the last good sample.
    } finally {
      _sampling = false;
    }
  }

  /// What the listeners can play right now.
  ({String kind, String? url, String id}) get _media0 {
    final uri = engine.currentUri;
    if (uri == null) return (kind: 'none', url: null, id: '');
    final id = '${uri.hashCode.toUnsigned(32)}';
    if (uri.startsWith('http://') || uri.startsWith('https://')) return (kind: 'url', url: uri, id: id);
    if (!uri.contains('://') && File(uri).existsSync()) return (kind: 'file', url: null, id: id);
    return (kind: 'none', url: null, id: id);
  }

  static Future<ServerSocket> _bindControl(int port) async {
    try {
      return await ServerSocket.bind(InternetAddress.anyIPv4, port);
    } on SocketException {
      return ServerSocket.bind(InternetAddress.anyIPv4, 0);
    }
  }

  static Future<HttpServer> _bindMedia() async {
    try {
      return await HttpServer.bind(InternetAddress.anyIPv4, mediaPortDefault);
    } on SocketException {
      return HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
  }

  Future<void> start({int port = controlPortDefault, String? fixedPin}) async {
    if (active) return;
    error = null;
    try {
      pin = fixedPin ?? (_rand.nextInt(9000) + 1000).toString();
      _control = await _bindControl(port);
      _control!.listen(_onClient, onError: (_) {});
      _media = await _bindMedia();
      _media!.listen(_onHttp, onError: (_) {});
      addresses = await localAddresses();
      try {
        _beacon = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)..broadcastEnabled = true;
        _beaconTimer = Timer.periodic(const Duration(seconds: 1), (_) => _sendBeacon());
      } catch (_) {
        // No broadcast (some networks): listeners scan or type the address.
      }
      await _samplePosition(); // so the very first answer is already right
      _posTimer = Timer.periodic(const Duration(milliseconds: 100), (_) => _samplePosition());
      _cleanup = Timer.periodic(const Duration(seconds: 2), (_) async {
        final before = listeners.length;
        listeners.removeWhere((l) => l.gone);
        // Wi-Fi may change (hotspot turned on...): keep the shown address right.
        addresses = await localAddresses();
        if (listeners.length != before) notifyListeners();
      });
      await _stayAwake('share', true);
    } catch (e) {
      error = 'Could not start sharing: $e';
      await stop();
    }
    notifyListeners();
  }

  Future<void> stop() async {
    _beaconTimer?.cancel();
    _cleanup?.cancel();
    _posTimer?.cancel();
    _beaconTimer = _cleanup = _posTimer = null;
    _beacon?.close();
    _beacon = null;
    for (final s in _sockets.toList()) {
      s.destroy();
    }
    _sockets.clear();
    for (final t in _grace.values) {
      t.cancel();
    }
    _grace.clear();
    await _control?.close();
    await _media?.close(force: true);
    _control = null;
    _media = null;
    _tokens.clear();
    listeners.clear();
    _failures.clear();
    _totalFailures = 0;
    await _stayAwake('share', false);
    notifyListeners();
  }

  Map<String, Object?> get _info => {
        'cap': _protocol,
        'id': _instanceId,
        'name': deviceLabel,
        'port': controlPort,
        'title': _titleOf(engine.currentUri),
      };

  void _sendBeacon() {
    final b = _beacon;
    if (b == null) return;
    final m = utf8.encode(jsonEncode(_info));
    // The general broadcast address, plus each network's own (x.y.z.255):
    // many phones and routers only pass the second kind.
    final targets = {'255.255.255.255', for (final a in addresses) '${a.substring(0, a.lastIndexOf('.'))}.255'};
    for (final t in targets) {
      try {
        b.send(m, InternetAddress(t), beaconPort);
      } catch (_) {}
    }
  }

  static String _titleOf(String? uri) {
    if (uri == null) return '';
    final s = uri.replaceAll('\\', '/');
    return Uri.decodeComponent(s.substring(s.lastIndexOf('/') + 1));
  }

  // ------------------------------------------------------------ control
  void _onClient(Socket s) {
    _sockets.add(s);
    final addr = s.remoteAddress.address;
    String? token;
    WifiListener? who;
    s.setOption(SocketOption.tcpNoDelay, true);
    final lines = s.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
    late StreamSubscription<String> sub;
    sub = lines.listen((line) {
      if (line.length > 4096) return s.destroy();
      Map<String, dynamic> msg;
      try {
        msg = jsonDecode(line) as Map<String, dynamic>;
      } catch (_) {
        return s.destroy();
      }
      switch (msg['t']) {
        case 'probe':
          // A phone scanning the network: say who we are (no film details).
          _send(s, {'t': 'info', ..._info});
          s.close();
        case 'hello':
          final f = _failures[addr];
          if (f != null && f.$1 >= 5 && DateTime.now().isBefore(f.$2)) {
            _send(s, {'t': 'denied', 'why': 'Too many wrong codes. Wait 2 minutes.'});
            return s.destroy();
          }
          if (msg['pin'] != pin) {
            final n = (f?.$1 ?? 0) + 1;
            _failures[addr] = (n, DateTime.now().add(const Duration(minutes: 2)));
            if (++_totalFailures >= 30) pin = (_rand.nextInt(9000) + 1000).toString(); // stop guessing
            _send(s, {'t': 'denied', 'why': 'Wrong code'});
            notifyListeners();
            return s.destroy();
          }
          _failures.remove(addr);
          final resume = msg['resume'];
          if (resume is String && _tokens.contains(resume)) {
            token = resume; // reconnect after a Wi-Fi hiccup: same stream
            _grace.remove(resume)?.cancel();
          } else {
            token = List.generate(24, (_) => _rand.nextInt(16).toRadixString(16)).join();
            _tokens.add(token!);
          }
          final name = _short('${msg['name'] ?? 'Listener'}');
          listeners.removeWhere((l) => l.address == addr && l.name == name); // a reconnect
          who = WifiListener(name, addr);
          listeners.add(who!);
          notifyListeners();
          _send(s, {'t': 'welcome', 'token': token, 'media': _media?.port, 'name': deviceLabel});
        case 'ping':
          if (token == null) return s.destroy();
          final drift = (msg['drift'] as num?)?.toInt() ?? 0;
          final w = who!..lastSeen = DateTime.now();
          if ((w.driftMs - drift).abs() > 20) {
            w.driftMs = drift;
            notifyListeners();
          }
          final m = _media0;
          // Answered immediately from the sampled position: never blocks.
          _send(s, {
            't': 'state',
            'id': msg['id'],
            'pos': _positionNow,
            'playing': engine.playing,
            'buffering': engine.buffering,
            'rate': engine.rate,
            'kind': m.kind,
            'media': m.id,
            'url': m.url,
            'title': _titleOf(engine.currentUri),
            'aid': engine.audioTrackId,
          });
      }
    }, onDone: () {
      _sockets.remove(s);
      final t = token;
      if (t != null) {
        _grace.remove(t)?.cancel();
        _grace[t] = Timer(const Duration(seconds: 60), () {
          _grace.remove(t);
          _tokens.remove(t);
        });
      }
      if (who != null) {
        listeners.remove(who);
        notifyListeners();
      }
      sub.cancel();
    }, onError: (_) => s.destroy());
  }

  static String _short(String s) => s.length > 40 ? s.substring(0, 40) : s;

  /// What the QR code holds: everything needed to join, so the other phone
  /// just scans it (no typing). Example: cap://join?ip=192.168.1.5&port=47810&pin=1234
  String? get joinLink {
    if (!active || addresses.isEmpty) return null;
    return Uri(scheme: 'cap', host: 'join', queryParameters: {
      'ip': addresses.first,
      'port': '$controlPort',
      'pin': pin,
      'name': deviceLabel,
    }).toString();
  }

  void _send(Socket s, Map<String, Object?> m) {
    try {
      s.writeln(jsonEncode(m));
    } catch (_) {}
  }

  // -------------------------------------------------------------- media
  /// `GET /m/{token}/{mediaId}`: the film file, with Range support.
  Future<void> _onHttp(HttpRequest req) async {
    final res = req.response;
    try {
      final parts = req.uri.pathSegments;
      final m = _media0;
      if (parts.length != 3 || parts[0] != 'm' || !_tokens.contains(parts[1]) || m.kind != 'file' ||
          (req.method != 'GET' && req.method != 'HEAD')) {
        res.statusCode = HttpStatus.notFound;
        return await res.close();
      }
      final file = File(engine.currentUri!);
      final len = await file.length();
      var start = 0, end = len - 1;
      final range = req.headers.value(HttpHeaders.rangeHeader);
      res.headers
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..contentType = ContentType.binary;
      if (range != null) {
        final r = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
        if (r != null) {
          if (r.group(1)!.isNotEmpty) start = int.parse(r.group(1)!);
          if (r.group(2)!.isNotEmpty) end = min(int.parse(r.group(2)!), len - 1);
          if (r.group(1)!.isEmpty && r.group(2)!.isNotEmpty) {
            start = max(0, len - int.parse(r.group(2)!));
            end = len - 1;
          }
        }
        if (start > end || start >= len) {
          res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$len');
          return await res.close();
        }
        res.statusCode = HttpStatus.partialContent;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$len');
      }
      res.contentLength = end - start + 1;
      if (req.method == 'HEAD') return await res.close();
      await res.addStream(file.openRead(start, end + 1));
      await res.close();
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }
}

// ==========================================================================
// Listener
// ==========================================================================

class FoundHost {
  FoundHost(this.address, this.port, this.name, this.title);
  final String address;
  final int port;
  final String name;
  final String title;
  DateTime seen = DateTime.now();
  String get key => '$address:$port';
}

/// Asks one address whether Cap is sharing there (null = no).
Future<FoundHost?> probeHost(String address, {int port = controlPortDefault}) async {
  Socket? s;
  try {
    s = await Socket.connect(address, port, timeout: const Duration(milliseconds: 700));
    s.writeln(jsonEncode({'t': 'probe'}));
    final line = await s
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 2));
    final m = jsonDecode(line) as Map<String, dynamic>;
    if (m['t'] != 'info' || m['cap'] != _protocol || m['id'] == _instanceId) return null;
    return FoundHost(address, (m['port'] as num?)?.toInt() ?? port, '${m['name']}', '${m['title'] ?? ''}');
  } catch (_) {
    return null;
  } finally {
    s?.destroy();
  }
}

enum ListenState { idle, connecting, listening, reconnecting, failed }

class WifiListenSession extends ChangeNotifier {
  WifiListenSession(this.settings);
  final CapSettings settings;
  static const _net = MethodChannel('cap/net');

  // ---------------------------------------------------------- discovery
  final hosts = <String, FoundHost>{};
  RawDatagramSocket? _disc;
  Timer? _discTimer;
  bool scanning = false;
  bool _discovering = false;

  void _found(FoundHost h) {
    final old = hosts[h.key];
    if (old != null) {
      old.seen = DateTime.now();
      if (old.title == h.title && old.name == h.name) return;
    }
    hosts[h.key] = h;
    notifyListeners();
  }

  /// Listens for beacons, and scans the network once ([scan]); the user can
  /// scan again with a button. No repeated scanning: knocking on 254
  /// addresses every few seconds congests phone Wi-Fi and causes dropouts.
  Future<void> startDiscovery({bool scan = true}) async {
    if (_discovering) return;
    _discovering = true;
    try {
      await _net.invokeMethod<void>('multicast', {'on': true});
    } catch (_) {}
    try {
      _disc = await RawDatagramSocket.bind(InternetAddress.anyIPv4, beaconPort, reuseAddress: true);
      _disc!.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final d = _disc?.receive();
        if (d == null || d.data.length > 2048) return;
        try {
          final m = jsonDecode(utf8.decode(d.data)) as Map<String, dynamic>;
          if (m['cap'] != _protocol || m['id'] == _instanceId) return;
          _found(FoundHost(d.address.address, (m['port'] as num).toInt(), '${m['name']}', '${m['title'] ?? ''}'));
        } catch (_) {}
      });
    } catch (_) {
      // Port busy: the network scan still finds hosts.
    }
    _discTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      final before = hosts.length;
      hosts.removeWhere((_, h) => DateTime.now().difference(h.seen) > const Duration(seconds: 25));
      if (hosts.length != before) notifyListeners();
    });
    if (scan) scanNetwork();
  }

  /// Knocks on Cap's port at every address of this Wi-Fi / hotspot network
  /// (x.y.z.1 – x.y.z.254). Works where broadcasts are blocked.
  Future<void> scanNetwork() async {
    if (scanning || state == ListenState.listening || state == ListenState.reconnecting) return;
    scanning = true;
    notifyListeners();
    try {
      final mine = await localAddresses();
      final targets = <String>[];
      for (final a in mine.take(2)) {
        final base = a.substring(0, a.lastIndexOf('.'));
        for (var i = 1; i < 255; i++) {
          final t = '$base.$i';
          if (!mine.contains(t)) targets.add(t);
        }
      }
      const batch = 32;
      for (var i = 0; i < targets.length && _discovering; i += batch) {
        final found = await Future.wait(targets.skip(i).take(batch).map(probeHost));
        for (final h in found) {
          if (h != null) _found(h);
        }
      }
    } finally {
      scanning = false;
      notifyListeners();
    }
  }

  void stopDiscovery() {
    _discovering = false;
    _discTimer?.cancel();
    _discTimer = null;
    _disc?.close();
    _disc = null;
    _net.invokeMethod<void>('multicast', {'on': false}).catchError((Object _) {});
  }

  // -------------------------------------------------------------- listen
  ListenState state = ListenState.idle;
  String? message;
  String hostName = '';
  String title = '';
  bool hostPlaying = false;
  bool hostHasFilm = false;
  final drift = ValueNotifier<int>(0);
  double volume = 100;

  /// Plays this phone ahead by this many ms, to make up for slower
  /// Bluetooth headphones here than on the host (- = behind).
  int get lipSync => settings.wifiLipSyncMs;

  /// Show the film on this device too (mirroring), not just its sound.
  bool withVideo = false;
  VideoController? video;

  Socket? _sock;
  Player? _player;
  Timer? _tick;
  String? _token, _mediaId, _aid, _host;
  int? _mediaPort;
  int _pingId = 0, _cooldown = 0;
  final _sent = <int, int>{};
  final _recent = <int>[];
  final _clock = Stopwatch()..start();

  NativePlayer get _native => _player!.platform as NativePlayer;

  int? _port;
  String? _pin;
  int _retries = 0;
  bool _busy = false;
  int _lastReply = 0;
  Timer? _retryTimer;

  /// Joins a sharing device. If the connection drops later (Wi-Fi hiccup,
  /// screen off), it reconnects by itself for up to two minutes while the
  /// already-buffered film keeps playing.
  Future<void> connect(String host, int port, String pin) async {
    await leave();
    _host = host;
    _port = port;
    _pin = pin;
    state = ListenState.connecting;
    message = null;
    notifyListeners();
    await _open();
  }

  Future<void> _open() async {
    try {
      final s = await Socket.connect(_host!, _port!, timeout: const Duration(seconds: 5));
      s.setOption(SocketOption.tcpNoDelay, true);
      _sock = s;
      final lines = s.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
      lines.listen(_onLine, onDone: () => _lost(s), onError: (_) => _lost(s), cancelOnError: true);
      s.writeln(jsonEncode({'t': 'hello', 'pin': _pin, 'name': deviceLabel, 'resume': _token}));
    } catch (_) {
      if (state == ListenState.reconnecting) return _retry();
      _fail('Could not reach $_host. Are both on the same Wi-Fi?');
    }
  }

  /// The control connection dropped: keep playing and try again.
  void _lost(Socket s) {
    if (!identical(s, _sock)) return;
    _sock = null;
    s.destroy();
    if (state == ListenState.listening || state == ListenState.reconnecting) {
      state = ListenState.reconnecting;
      notifyListeners();
      // Only show the warning if it doesn't come back within 3 seconds.
      Timer(const Duration(seconds: 3), () {
        if (state == ListenState.reconnecting) {
          message = 'Connection lost. Reconnecting…';
          notifyListeners();
        }
      });
      _retry();
    } else if (state != ListenState.idle && state != ListenState.failed) {
      _fail(message ?? 'The other device stopped sharing.');
    }
  }

  void _retry() {
    _retryTimer?.cancel();
    if (++_retries > 60) return _fail('Lost the other device. Check that it is still sharing.');
    _retryTimer = Timer(Duration(milliseconds: _retries == 1 ? 200 : 1500), () {
      if (state == ListenState.reconnecting) _open();
    });
  }

  void _fail(String why) {
    message = why;
    _teardown();
    state = ListenState.failed;
    notifyListeners();
  }

  Future<void> leave() async {
    _teardown();
    state = ListenState.idle;
    notifyListeners();
  }

  void _teardown() {
    _tick?.cancel();
    _tick = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _retries = 0;
    _sock?.destroy();
    _sock = null;
    final p = _player;
    _player = null;
    video = null;
    p?.dispose();
    if (p != null) _stayAwake('listen', false);
    _token = _mediaId = _aid = null;
    _sent.clear();
    _recent.clear();
    _busy = false;
    hostHasFilm = false;
    drift.value = 0;
  }

  Future<void> _onLine(String line) async {
    Map<String, dynamic> m;
    try {
      m = jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['t']) {
      case 'denied':
        message = '${m['why'] ?? 'Not allowed'}';
        _fail(message!);
      case 'welcome':
        final token = m['token'] as String?;
        if (token != _token) _mediaId = null; // new stream address: reopen
        _token = token;
        _mediaPort = (m['media'] as num?)?.toInt();
        hostName = '${m['name'] ?? 'Cap'}';
        _retries = 0;
        _lastReply = _clock.elapsedMilliseconds;
        state = ListenState.listening;
        message = null;
        if (_player == null) {
          final p = Player(configuration: const PlayerConfiguration(title: 'Cap listener'));
          _player = p;
          video = VideoController(p);
          if (!withVideo) await _native.setProperty('vid', 'no');
          await _native.setProperty('sid', 'no');
          await _native.setProperty('volume-max', '200');
          // Ride out Wi-Fi hiccups: big read-ahead, and ffmpeg reconnects
          // the film stream by itself.
          await _native.setProperty('cache', 'yes');
          await _native.setProperty('cache-secs', '120');
          await _native.setProperty('demuxer-readahead-secs', '120');
          await _native.setProperty('demuxer-max-bytes', '400MiB');
          await _native.setProperty('network-timeout', '30');
          await _native.setProperty('stream-lavf-o',
              'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=4');
          await p.setVolume(volume);
          await _stayAwake('listen', true);
        }
        notifyListeners();
        _tick ??= Timer.periodic(const Duration(milliseconds: 300), (_) => _ping());
      case 'state':
        _lastReply = _clock.elapsedMilliseconds;
        if (_busy) return; // still applying the previous one: skip, never pile up
        _busy = true;
        try {
          await _onState(m);
        } finally {
          _busy = false;
        }
    }
  }

  void _ping() {
    final s = _sock;
    if (s == null) return;
    // Watchdog: no answer for 10 s means the link is dead even if the socket
    // hasn't noticed yet (Wi-Fi roaming, the other phone's screen off...).
    if (state == ListenState.listening && _clock.elapsedMilliseconds - _lastReply > 10000) {
      _lost(s);
      return;
    }
    final id = ++_pingId;
    _sent[id] = _clock.elapsedMicroseconds;
    _sent.removeWhere((k, _) => k < id - 30);
    try {
      s.writeln(jsonEncode({'t': 'ping', 'id': id, 'drift': drift.value}));
    } catch (_) {}
  }

  Future<void> _onState(Map<String, dynamic> m) async {
    final p = _player;
    final sentAt = _sent.remove(m['id']);
    if (p == null || sentAt == null) return;
    final rttMs = (_clock.elapsedMicroseconds - sentAt) / 1000.0;

    final newTitle = '${m['title'] ?? ''}';
    final playing = m['playing'] == true;
    final kind = m['kind'] as String? ?? 'none';
    final mediaId = '${m['media']}';
    final hasFilm = kind != 'none';
    if (newTitle != title || playing != hostPlaying || hasFilm != hostHasFilm) {
      title = newTitle;
      hostPlaying = playing;
      hostHasFilm = hasFilm;
      notifyListeners();
    }

    // New film on the host: open it here.
    if (mediaId != _mediaId) {
      _mediaId = mediaId;
      _aid = null;
      if (kind == 'file') {
        await p.open(Media('http://$_host:$_mediaPort/m/$_token/$mediaId'), play: false);
      } else if (kind == 'url' && m['url'] != null) {
        await p.open(Media(m['url'] as String), play: false);
      } else {
        await p.stop();
        message = mediaId.isEmpty ? null : 'This video can\'t be shared. Open it from a file on the other device.';
        notifyListeners();
        return;
      }
      message = null;
      _cooldown = 0;
      _recent.clear();
      notifyListeners();
    }
    if (!hasFilm) return;

    // Same audio language as the host.
    final aid = m['aid'] as String?;
    if (aid != null && aid != _aid && p.state.duration > Duration.zero) {
      _aid = aid;
      _native.setProperty('aid', aid);
    }

    final hostRate = (m['rate'] as num?)?.toDouble() ?? 1.0;
    final hostPos = (m['pos'] as num).toDouble() + (hostPlaying ? rttMs / 2 * hostRate : 0) + lipSync;

    if (!hostPlaying) {
      if (p.state.playing) await p.pause();
      final mine = await _position();
      if (mine != null && (mine - hostPos).abs() > 250 && p.state.duration > Duration.zero) {
        await p.seek(Duration(microseconds: (hostPos * 1000).round()));
      }
      return;
    }
    if (m['buffering'] == true || p.state.buffering) return;
    if (!p.state.playing) {
      await p.seek(Duration(microseconds: ((hostPos + 150) * 1000).round()));
      await p.play();
      _cooldown = 4;
      return;
    }
    if (_cooldown > 0) {
      _cooldown--;
      return;
    }
    if (rttMs > 300) return; // a Wi-Fi hiccup: this sample isn't trustworthy
    final mine = await _position();
    if (mine == null) return;
    _recent.add((mine - hostPos).round());
    if (_recent.length > 5) _recent.removeAt(0);
    final sorted = [..._recent]..sort();
    final d = sorted[sorted.length ~/ 2]; // median: ignores jitter
    drift.value = d;
    if (d.abs() > 300 && _recent.length >= 3) {
      // Hard resync, aiming a little ahead to absorb the network seek.
      await p.seek(Duration(microseconds: ((hostPos + 250) * 1000).round()));
      _recent.clear();
      _cooldown = 6;
    } else if (d.abs() > 35) {
      final correction = (-d / 4000).clamp(-0.05, 0.05);
      await p.setRate(hostRate * (1 + correction));
    } else if ((p.state.rate - hostRate).abs() > 0.0001) {
      await p.setRate(hostRate);
    }
  }

  Future<double?> _position() async {
    try {
      final v = double.tryParse(await _native.getProperty('time-pos'));
      return v == null ? null : v * 1000;
    } catch (_) {
      return null;
    }
  }

  Future<void> setWithVideo(bool on) async {
    withVideo = on;
    if (_player != null) {
      await _native.setProperty('vid', on ? 'auto' : 'no');
      _cooldown = 3;
      _recent.clear();
    }
    notifyListeners();
  }

  Future<void> setVolume(double v) async {
    volume = v;
    await _player?.setVolume(v);
    notifyListeners();
  }

  Future<void> setLipSync(int ms) async {
    settings.wifiLipSyncMs = ms;
    _recent.clear();
    notifyListeners();
  }
}

/// Reads a QR code made by [WifiShareHost.joinLink]; null if it isn't one.
({String ip, int port, String pin, String name})? parseJoinLink(String? text) {
  if (text == null) return null;
  final u = Uri.tryParse(text.trim());
  if (u == null || u.scheme != 'cap' || u.host != 'join') return null;
  final q = u.queryParameters;
  final ip = q['ip'] ?? '';
  final port = int.tryParse(q['port'] ?? '') ?? controlPortDefault;
  final pin = q['pin'] ?? '';
  if (!RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(ip) || !RegExp(r'^\d{4}$').hasMatch(pin)) return null;
  if (port <= 0 || port > 65535) return null;
  final name = q['name'] ?? ip;
  return (ip: ip, port: port, pin: pin, name: name.length > 40 ? name.substring(0, 40) : name);
}
