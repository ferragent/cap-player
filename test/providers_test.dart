import 'package:couple_audio_pair/core/languages.dart';
import 'package:couple_audio_pair/core/names.dart';
import 'package:couple_audio_pair/core/shortcuts.dart';
import 'package:couple_audio_pair/providers/subtitle_providers.dart';
import 'package:couple_audio_pair/providers/translation_providers.dart';
import 'package:couple_audio_pair/ui/subtitles_dialog.dart';
import 'package:couple_audio_pair/ui/tools_dialogs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('jump-to-time parsing', () {
    const total = Duration(hours: 2);
    expect(parseTimeInput('1:02:03', total), const Duration(hours: 1, minutes: 2, seconds: 3));
    expect(parseTimeInput('45:10', total), const Duration(minutes: 45, seconds: 10));
    expect(parseTimeInput('90', total), const Duration(seconds: 90));
    expect(parseTimeInput('50%', total), const Duration(hours: 1));
    expect(parseTimeInput('abc', total), isNull);
  });

  test('title/year split', () {
    expect(splitYear('Premam 2015').title, 'Premam');
    expect(splitYear('Premam 2015').year, 2015);
    expect(splitYear('Drishyam (2013)').year, 2013);
    expect(splitYear('Inception').year, isNull);
  });

  test('language helpers', () {
    expect(langByCode('ml').native, 'മലയാളം');
    expect(langByCode('ML').name, 'Malayalam');
    expect(langByCode('pt-br').code, 'pt-BR');
    expect(sarvamCode('or'), 'od-IN');
    expect(sarvamCode('ml'), 'ml-IN');
  });

  test('provider registries are consistent', () {
    for (final list in [subtitleProviders, translationProviders]) {
      final ids = list.map((p) => p.id).toList();
      expect(ids.toSet().length, ids.length, reason: 'duplicate provider ids');
    }
    expect(SubDlProvider().supports('ml'), isTrue);
    expect(SarvamTranslateProvider().supports('ml'), isTrue);
    expect(SarvamTranslateProvider().supports('fr'), isFalse);
    expect(MyMemoryProvider().supports('ml'), isTrue);
    expect(translationProviderById('nope').id, translationProviders.first.id);
  });

  test('every shortcut action is unique per key combination', () {
    final seen = <String>{};
    for (final b in defaultBindings) {
      final k = '${b.keys}|${b.action}';
      expect(seen.add(k), isTrue, reason: 'duplicate $k');
    }
    final combos = <String, CapAction>{};
    for (final b in defaultBindings) {
      final prev = combos[b.keys];
      expect(prev == null || prev == b.action, isTrue, reason: '${b.keys} bound to $prev and ${b.action}');
      combos[b.keys] = b.action;
    }
  });

  test('display names never throw on % in local paths', () {
    expect(displayName(r'D:\Movies\100% Love (2011).mkv'), '100% Love (2011).mkv');
    expect(displayName('C:/x/50%off.mp4', withExtension: false), '50%off');
    expect(displayName('https://cdn.example.com/My%20Movie.mp4?token=1'), 'My Movie.mp4');
    expect(displayName('https://bad.example.com/100%zz.mp4'), '100%zz.mp4');
  });
}
