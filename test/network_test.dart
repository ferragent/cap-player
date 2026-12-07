@Tags(['network'])
library;

import 'dart:io';

import 'package:couple_audio_pair/core/languages.dart';
import 'package:couple_audio_pair/core/settings.dart';
import 'package:couple_audio_pair/providers/subtitle_providers.dart';
import 'package:couple_audio_pair/providers/translation_providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Live checks against the free, keyless services. Run with:
///   flutter test --tags network
void main() {
  test('MyMemory translates into Malayalam without a key', () async {
    SharedPreferences.setMockInitialValues({});
    final s = await CapSettings.load();
    final out = await MyMemoryProvider().translate(['Where are you going?', 'I love you.'], langByCode('ml'), s);
    expect(out, hasLength(2));
    expect(out.every((t) => RegExp(r'[ഀ-ൿ]').hasMatch(t)), isTrue, reason: '$out');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('Wikidata finds the IMDb id for a Malayalam film', () async {
    expect(await lookupImdbId('Premam', year: 2015), 'tt4679210');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('Free subtitles: search and download a film subtitle with no key', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null; // real network for this live check
    final tmp = Directory.systemTemp.createTempSync('capsubs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tmp.path);
    SharedPreferences.setMockInitialValues({});
    final s = await CapSettings.load();
    final p = FreeSubtitlesProvider();
    expect(p.isConfigured(s), isTrue, reason: 'must work without any key');
    final q = SubtitleQuery(title: 'Premam', year: 2015, languages: ['en', 'ml']);
    final r = await p.search(q, s);
    expect(q.imdbId, 'tt4679210');
    expect(r, isNotEmpty);
    expect(r.every((x) => x.language == 'en' || x.language == 'ml'), isTrue);
    final path = await r.first.fetch();
    final text = File(path).readAsStringSync();
    expect(text, contains('-->'), reason: 'should be a real .srt file');
  }, timeout: const Timeout(Duration(seconds: 90)));
}
