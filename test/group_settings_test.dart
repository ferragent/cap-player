import 'package:couple_audio_pair/core/settings.dart';
import 'package:couple_audio_pair/core/cap_engine.dart';
import 'package:media_kit/media_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('call profiles are detected and both profiles map to one headset', () {
    const a2dp = AudioDevice('wasapi/{1}', 'Headphones (Leaf Bass X414)');
    const hfp = AudioDevice('wasapi/{2}', 'Headset (Leaf Bass X414 Hands-Free)');
    const other = AudioDevice('wasapi/{3}', 'Headphones (ACwO Fire +)');
    const speakers = AudioDevice('wasapi/{4}', 'Speakers (Realtek(R) Audio)');
    expect(isCallProfile(a2dp), isFalse);
    expect(isCallProfile(hfp), isTrue);
    expect(physicalKey(a2dp), physicalKey(hfp));
    expect(physicalKey(a2dp), isNot(physicalKey(other)));
    expect(physicalKey(speakers), 'realtek(r) audio');
  });

  test('latency is remembered per headphone and the last group is kept', () async {
    SharedPreferences.setMockInitialValues({});
    final s = await CapSettings.load(secrets: MemorySecretStore());
    expect(s.latencyFor('wasapi/{a}'), 0);
    expect(s.latencyFor('wasapi/{a}', 150), 150);
    s.setLatencyFor('wasapi/{a}', 220);
    s.setLatencyFor('wasapi/{b}', 40);
    s.setLatencyFor('auto', 999); // system default is never remembered
    expect(s.latencyFor('wasapi/{a}'), 220);
    expect(s.latencyFor('wasapi/{b}'), 40);
    expect(s.latencyFor('auto'), 0);

    s.lastGroup = ['wasapi/{a}', 'wasapi/{b}', 'wasapi/{c}', 'wasapi/{d}'];
    final again = await CapSettings.load(secrets: MemorySecretStore());
    expect(again.lastGroup.length, 4);
    expect(again.latencyFor('wasapi/{a}'), 220);
  });

  test('API keys go to the secret store, not the preferences file', () async {
    SharedPreferences.setMockInitialValues({'p.groq.key': 'old-plain-key', 'p.groq.model': 'whisper'});
    final store = MemorySecretStore();
    final s = await CapSettings.load(secrets: store);
    // migrated out of the plain file
    expect(store.data['p.groq.key'], 'old-plain-key');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('p.groq.key'), isNull);
    expect(s.get('groq.key'), 'old-plain-key');
    // normal fields stay in preferences
    expect(prefs.getString('p.groq.model'), 'whisper');
    s.set('azure.key', '  abc  ');
    expect(store.data['p.azure.key'], 'abc');
    expect(prefs.getString('p.azure.key'), isNull);
    s.set('azure.key', '');
    expect(store.data.containsKey('p.azure.key'), isFalse);
    await s.forgetAllSecrets();
    expect(s.get('groq.key'), '');
  });
}
