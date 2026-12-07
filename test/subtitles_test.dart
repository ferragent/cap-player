import 'package:couple_audio_pair/core/subtitles.dart';
import 'package:couple_audio_pair/ui/subtitles_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const srt = '''1
00:00:01,000 --> 00:00:03,500
<i>Hello there.</i>

2
00:00:04,000 --> 00:00:06,000
How are you?
I'm fine.

3
01:02:03,040 --> 01:02:05,000
Late line
''';

  test('parses SRT with tags, multi-line cues and hours', () {
    final cues = parseSubtitles(srt);
    expect(cues, hasLength(3));
    expect(cues[0].text, 'Hello there.');
    expect(cues[1].text, "How are you?\nI'm fine.");
    expect(cues[2].start, const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 40));
  });

  test('parses WebVTT with short timestamps', () {
    final cues = parseSubtitles('WEBVTT\n\n00:01.500 --> 00:03.000\nHi\n');
    expect(cues.single.start, const Duration(milliseconds: 1500));
    expect(cues.single.text, 'Hi');
  });

  test('cueIndexAt finds the visible cue or -1', () {
    final cues = parseSubtitles(srt);
    expect(cueIndexAt(cues, const Duration(seconds: 2)), 0);
    expect(cueIndexAt(cues, const Duration(seconds: 5)), 1);
    expect(cueIndexAt(cues, const Duration(milliseconds: 3700)), -1);
    expect(cueIndexAt(cues, Duration.zero), -1);
  });

  test('SRT round-trip', () {
    final cues = parseSubtitles(srt);
    final again = parseSubtitles(toSrt(cues));
    expect(again.map((c) => c.text), cues.map((c) => c.text));
    expect(again.last.end, cues.last.end);
  });

  test('guessTitle cleans release file names', () {
    expect(guessTitle('C:/m/The.Great.Movie.2019.1080p.BluRay.x264.mkv'), 'The Great Movie 2019');
    expect(guessTitle('Premam_720p_WEBRip.mp4'), 'Premam');
  });
}
