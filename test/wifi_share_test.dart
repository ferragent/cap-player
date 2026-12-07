import 'dart:convert';
import 'dart:io';

import 'package:couple_audio_pair/services/wifi_share.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSource implements ShareSource {
  FakeSource(this.currentUri);
  @override
  String? currentUri;
  /// Simulates a slow player: the host must still answer at once.
  Duration delay = Duration.zero;
  @override
  Future<Duration> precisePosition() async {
    await Future<void>.delayed(delay);
    return const Duration(milliseconds: 61234);
  }
  @override
  bool playing = true;
  @override
  bool get buffering => false;
  @override
  double get rate => 1.0;
  @override
  String get audioTrackId => '2';
}

/// Sends one line, returns the reply lines.
Future<List<Map<String, dynamic>>> talk(int port, List<Map<String, Object?>> msgs, {int replies = 1}) async {
  final s = await Socket.connect('127.0.0.1', port);
  final out = <Map<String, dynamic>>[];
  final lines = s.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
  final done = lines.take(replies).forEach((l) => out.add(jsonDecode(l) as Map<String, dynamic>));
  for (final m in msgs) {
    s.writeln(jsonEncode(m));
  }
  await done.timeout(const Duration(seconds: 5), onTimeout: () {});
  s.destroy();
  return out;
}

void main() {
  late Directory dir;
  late File film;
  late WifiShareHost host;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cap_wifi');
    film = File('${dir.path}${Platform.pathSeparator}film.mkv');
    await film.writeAsBytes(List.generate(100000, (i) => i % 251));
    host = WifiShareHost(FakeSource(film.path));
    await host.start();
  });

  tearDown(() async {
    await host.stop();
    await dir.delete(recursive: true);
  });

  test('wrong code is refused, right code gets state and the file', () async {
    expect(host.active, isTrue);
    expect(host.pin, hasLength(4));

    final bad = await talk(host.controlPort, [{'t': 'hello', 'pin': '0000' == host.pin ? '1111' : '0000'}]);
    expect(bad.single['t'], 'denied');

    // Stay connected: the file is only served while the listener is connected.
    final sock = await Socket.connect('127.0.0.1', host.controlPort);
    final lines = sock.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
    final replies = <Map<String, dynamic>>[];
    final got2 = lines.take(2).forEach((l) => replies.add(jsonDecode(l) as Map<String, dynamic>));
    sock.writeln(jsonEncode({'t': 'hello', 'pin': host.pin, 'name': 'Test phone'}));
    sock.writeln(jsonEncode({'t': 'ping', 'id': 1, 'drift': 12}));
    await got2.timeout(const Duration(seconds: 5));
    final r = replies;
    expect(r[0]['t'], 'welcome');
    expect(host.listeners.single.name, 'Test phone');
    final st = r[1];
    expect(st['t'], 'state');
    expect(st['pos'], closeTo(61234, 400)); // sampled, projected forward
    expect(st['kind'], 'file');
    expect(st['aid'], '2');

    // The file streams with Range support, only with a valid token.
    final token = r[0]['token'] as String;
    final port = r[0]['media'] as int;
    final client = HttpClient();
    final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port/m/$token/${st['media']}'));
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=1000-1999');
    final res = await req.close();
    final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
    expect(res.statusCode, HttpStatus.partialContent);
    expect(body, hasLength(1000));
    expect(body.first, 1000 % 251);
    expect(res.headers.value(HttpHeaders.contentRangeHeader), 'bytes 1000-1999/100000');

    final bogus = await (await client.getUrl(Uri.parse('http://127.0.0.1:$port/m/nope/${st['media']}'))).close();
    expect(bogus.statusCode, HttpStatus.notFound);
    await bogus.drain<void>();
    client.close(force: true);

    // A dropped connection keeps the stream for a grace period, and the
    // listener can resume with the same token...
    sock.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(host.listeners, isEmpty);
    final again = await talk(host.controlPort, [
      {'t': 'hello', 'pin': host.pin, 'name': 'Test phone', 'resume': token},
    ]);
    expect(again.single['t'], 'welcome');
    expect(again.single['token'], token);

    // ...but turning sharing off revokes everything.
    await host.stop();
    final c2 = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    await expectLater(
      () async => (await c2.getUrl(Uri.parse('http://127.0.0.1:$port/m/$token/${st['media']}'))).close(),
      throwsA(isA<SocketException>()),
    );
    c2.close(force: true);
  });

  test('five wrong codes lock that address out', () async {
    final wrong = host.pin == '1234' ? '4321' : '1234';
    for (var i = 0; i < 5; i++) {
      await talk(host.controlPort, [{'t': 'hello', 'pin': wrong}]);
    }
    final r = await talk(host.controlPort, [{'t': 'hello', 'pin': host.pin}]);
    expect(r.single['t'], 'denied');
    expect(r.single['why'], contains('Too many'));
  });

  test('a scanning phone finds the host by its IP (no broadcast needed)', () async {
    final h = await probeHost('127.0.0.1', port: host.controlPort);
    // Same running Cap would be ignored; the test host has the same id, so
    // probe with a raw socket instead to check the reply.
    expect(h, isNull);
    final s = await Socket.connect('127.0.0.1', host.controlPort);
    final reply = s.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).first;
    s.writeln(jsonEncode({'t': 'probe'}));
    final m = jsonDecode(await reply.timeout(const Duration(seconds: 3))) as Map<String, dynamic>;
    expect(m['t'], 'info');
    expect(m['port'], host.controlPort);
    expect(m.containsKey('pin'), isFalse);
    s.destroy();
  });

  test('pings are answered at once even when the player is slow', () async {
    final src = FakeSource(film.path)..delay = const Duration(seconds: 3);
    final slow = WifiShareHost(src);
    await slow.start(port: 0);
    final sock = await Socket.connect('127.0.0.1', slow.controlPort);
    final lines = sock.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
    final replies = <Map<String, dynamic>>[];
    final got = lines.take(4).forEach((l) => replies.add(jsonDecode(l) as Map<String, dynamic>));
    sock.writeln(jsonEncode({'t': 'hello', 'pin': slow.pin, 'name': 'Wife phone'}));
    final watch = Stopwatch()..start();
    for (var i = 1; i <= 3; i++) {
      sock.writeln(jsonEncode({'t': 'ping', 'id': i}));
    }
    await got.timeout(const Duration(seconds: 2));
    expect(watch.elapsedMilliseconds, lessThan(1000));
    expect(replies.where((r) => r['t'] == 'state'), hasLength(3));
    sock.destroy();
    await slow.stop();
  });

  test('QR code holds everything needed to join, and nothing else is accepted', () {
    host.addresses = ['192.168.1.5'];
    final link = host.joinLink!;
    final j = parseJoinLink(link)!;
    expect(j.ip, '192.168.1.5');
    expect(j.port, host.controlPort);
    expect(j.pin, host.pin);
    expect(parseJoinLink('https://example.com'), isNull);
    expect(parseJoinLink('cap://join?ip=evil.com&pin=1234'), isNull);
    expect(parseJoinLink('cap://join?ip=192.168.1.5&pin=12'), isNull);
  });
}
