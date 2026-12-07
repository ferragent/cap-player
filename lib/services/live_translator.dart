import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/cap_engine.dart';
import '../core/languages.dart';
import '../core/settings.dart';
import '../providers/provider_base.dart';
import '../core/subtitles.dart';
import '../providers/stt_providers.dart';
import '../providers/translation_providers.dart';

enum TranslateSource { subtitleFile, embeddedSubtitle, speech }

/// Live translation of what is being said into the target language
/// (Malayalam by default). While it is on, the translation *replaces* the
/// original subtitle on screen (Cap always shows a single subtitle).
///
/// The translation service is whichever the user picked in Online services:
/// free (MyMemory, LibreTranslate, Ollama…) or AI (Claude, Gemini, any
/// OpenAI-compatible API).
///
/// Sources, best first:
///  1. A subtitle file (downloaded, opened, or extracted from the video):
///     translation runs ahead of the playhead.
///  2. The embedded subtitle track as it plays, line by line.
///  3. No subtitles (desktop): ffmpeg + speech-to-text, then translation.
class LiveTranslator extends ChangeNotifier {
  LiveTranslator(this.engine, this.settings);

  final CapEngine engine;
  final CapSettings settings;

  bool enabled = false;
  TranslateSource? source;
  String status = '';

  /// Translated text to display right now (null = nothing).
  final ValueNotifier<String?> current = ValueNotifier(null);

  /// Index of the cue on screen (file/speech modes), -1 when none.
  final ValueNotifier<int> currentIndex = ValueNotifier(-1);

  /// Cues the user loaded through CAP (file / online search). Set by the UI.
  List<Cue>? loadedSubtitleCues;

  List<Cue> _cues = [];
  final Map<int, String> _done = {};
  final Set<int> _requestedBatches = {};
  int _inFlight = 0;

  final Map<String, String> _lineCache = {};
  StreamSubscription<List<String>>? _subtitleSub;
  Timer? _ticker;
  bool _speechBusy = false;
  Duration _heardFrom = Duration.zero, _heardUntil = Duration.zero;
  int _generation = 0;

  Lang get target => langByCode(settings.targetLanguage);
  TranslationProvider get provider => translationProviderById(settings.translationProvider);
  int get _batch => provider.isAi ? 40 : 12;

  List<Cue> get cues => _cues;
  String? translationAt(int i) => _done[i];

  Future<void> toggle() => enabled ? stop() : start();

  Future<void> start() async {
    await stop();
    if (!engine.hasMedia) return _status('Open a video first.');
    final prov = provider;
    if (!prov.isConfigured(settings)) {
      return _status('${prov.name}: add its details in Settings → Online services.');
    }
    if (!prov.supports(target.code)) {
      return _status('${prov.name} cannot translate into ${target.name}. Pick another service.');
    }
    enabled = true;
    _generation++;

    final file = loadedSubtitleCues;
    if (file != null && file.isNotEmpty) {
      _startFileMode(file, 'subtitle file');
    } else {
      final extracted = await _extractEmbeddedSubtitles();
      if (extracted != null && extracted.isNotEmpty) {
        _startFileMode(extracted, 'embedded subtitles');
      } else if (_hasEmbeddedSubtitleTrack) {
        _startEmbeddedMode();
      } else if (_canDoSpeech) {
        _startSpeechMode();
      } else {
        enabled = false;
        _status(Platform.isAndroid || Platform.isIOS
            ? 'This video has no subtitles. Download some first (subtitle icon); '
                'speech translation is desktop-only for now.'
            : 'This video has no subtitles. Download some (Ctrl+U), or set up '
                'ffmpeg and a speech-to-text service for speech translation.');
        return;
      }
    }
    _ticker = Timer.periodic(const Duration(milliseconds: 150), (_) => _tick());
    engine.osd('${target.name} translation ON · ${prov.name}');
    notifyListeners();
  }

  Future<void> stop() async {
    _generation++;
    enabled = false;
    _ticker?.cancel();
    await _subtitleSub?.cancel();
    _subtitleSub = null;
    _cues = [];
    _done.clear();
    _requestedBatches.clear();
    _inFlight = 0;
    current.value = null;
    currentIndex.value = -1;
    source = null;
    status = '';
    notifyListeners();
  }

  void _status(String s) {
    status = s;
    notifyListeners();
  }

  // -------------------------------------------------------- file mode
  void _startFileMode(List<Cue> cues, String label) {
    source = TranslateSource.subtitleFile;
    _cues = cues;
    _status('Translating $label → ${target.name}…');
  }

  void _tick() {
    if (!enabled || source == TranslateSource.embeddedSubtitle) return;
    final pos = engine.main.state.position + Duration(milliseconds: engine.subtitleDelayMs);
    if (_cues.isEmpty) {
      current.value = null;
      currentIndex.value = -1;
      return;
    }
    final idx = cueIndexAt(_cues, pos);
    currentIndex.value = idx;
    current.value = idx >= 0 ? _done[idx] : null;
    if (source == TranslateSource.subtitleFile) {
      final anchor = idx >= 0 ? idx : _firstCueAfter(pos);
      final b0 = anchor ~/ _batch;
      for (final b in [b0, b0 + 1, b0 + 2]) {
        _requestBatch(b);
      }
    }
  }

  int _firstCueAfter(Duration t) {
    for (var i = 0; i < _cues.length; i++) {
      if (_cues[i].start >= t) return i;
    }
    return _cues.length - 1;
  }

  void _requestBatch(int b) {
    final start = b * _batch;
    if (start >= _cues.length || _requestedBatches.contains(b) || _inFlight >= 2) return;
    _requestedBatches.add(b);
    _inFlight++;
    final gen = _generation;
    final end = (start + _batch).clamp(0, _cues.length);
    final lines = [for (var i = start; i < end; i++) _cues[i].text];
    final ctx = [for (var i = (start - 5).clamp(0, start); i < start; i++) _cues[i].text];
    provider.translate(lines, target, settings, context: ctx).then((out) {
      if (gen != _generation) return;
      for (var i = 0; i < out.length; i++) {
        _done[start + i] = out[i];
      }
      _status('${target.name} translation active (${_done.length}/${_cues.length} lines ready)');
    }).catchError((Object e) {
      if (gen != _generation) return;
      _requestedBatches.remove(b); // retry on a later tick
      _status('Translation error: $e');
    }).whenComplete(() {
      if (gen == _generation) _inFlight--;
    });
  }

  // ---------------------------------------------------- embedded mode
  bool get _hasEmbeddedSubtitleTrack =>
      engine.main.state.tracks.subtitle.any((s) => s.id != 'no' && s.id != 'auto');

  void _startEmbeddedMode() {
    source = TranslateSource.embeddedSubtitle;
    final st = engine.main.state;
    if (st.track.subtitle.id == 'no') {
      engine.main.setSubtitleTrack(st.tracks.subtitle.firstWhere((s) => s.id != 'no' && s.id != 'auto'));
    }
    _status('Translating subtitles live → ${target.name}');
    final gen = _generation;
    _subtitleSub = engine.main.stream.subtitle.listen((lines) async {
      final text = lines.where((l) => l.trim().isNotEmpty).join('\n').trim();
      if (text.isEmpty) {
        current.value = null;
        return;
      }
      final cached = _lineCache[text];
      if (cached != null) {
        current.value = cached;
        return;
      }
      try {
        final out = await provider.translate([text], target, settings);
        if (gen != _generation) return;
        _lineCache[text] = out.first;
        final now = engine.main.state.subtitle.join('\n').trim();
        if (now == text) current.value = out.first;
      } catch (e) {
        if (gen == _generation) _status('Translation error: $e');
      }
    });
  }

  // -------------------------------------------- ffmpeg helpers (desktop)
  bool get _isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  String get _ffmpeg => settings.ffmpegPath.isNotEmpty ? settings.ffmpegPath : 'ffmpeg';

  Future<bool> _ffmpegWorks() async {
    if (!_isDesktop) return false;
    try {
      return (await Process.run(_ffmpeg, ['-version'])).exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  SttProvider get _stt => sttProviderById(settings.sttProvider);
  bool get _canDoSpeech => _isDesktop && _stt.isConfigured(settings);

  Future<List<Cue>?> _extractEmbeddedSubtitles() async {
    final uri = engine.currentUri;
    if (uri == null || !_hasEmbeddedSubtitleTrack || !await _ffmpegWorks()) return null;
    final st = engine.main.state;
    final tracks = st.tracks.subtitle.where((s) => s.id != 'no' && s.id != 'auto').toList();
    var sel = tracks.indexWhere((s) => s.id == st.track.subtitle.id);
    if (sel < 0) sel = 0;
    if (tracks[sel].uri) return null;
    _status('Reading subtitles from the video…');
    try {
      final r = await Process.run(_ffmpeg,
          ['-hide_banner', '-loglevel', 'error', '-i', uri, '-map', '0:s:$sel', '-f', 'srt', '-'],
          stdoutEncoding: utf8);
      if (r.exitCode != 0) return null;
      final cues = parseSubtitles(r.stdout as String);
      return cues.isEmpty ? null : cues;
    } catch (_) {
      return null; // image-based subtitles (PGS/VobSub) can't be converted
    }
  }

  // ------------------------------------------------------- speech mode
  void _startSpeechMode() {
    source = TranslateSource.speech;
    _cues = [];
    _heardFrom = _heardUntil = engine.main.state.position;
    _status('Listening to the audio… first lines in a few seconds');
    _speechLoop(_generation);
  }

  Future<void> _speechLoop(int gen) async {
    if (!await _ffmpegWorks()) {
      _status('ffmpeg not found. Install it or set its path in Settings.');
      return;
    }
    const chunk = Duration(seconds: 20);
    while (enabled && gen == _generation) {
      final pos = engine.main.state.position;
      if (pos < _heardFrom - const Duration(seconds: 2) || pos > _heardUntil + const Duration(seconds: 5)) {
        _cues = [];
        _done.clear();
        _heardFrom = _heardUntil = pos;
      }
      if (_heardUntil - pos > const Duration(seconds: 45) || _speechBusy) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        continue;
      }
      _speechBusy = true;
      final from = _heardUntil;
      try {
        final segs = await _transcribe(from, chunk);
        if (gen != _generation) return;
        if (segs.isNotEmpty) {
          final out = await provider.translate(
            segs.map((s) => s.text).toList(), target, settings,
            context: _cues.reversed.take(4).map((c) => c.text).toList().reversed.toList(),
          );
          if (gen != _generation) return;
          for (var i = 0; i < segs.length; i++) {
            _cues.add(segs[i]);
            _done[_cues.length - 1] = out[i];
          }
        }
        _heardUntil = from + chunk;
        _status('${target.name} speech translation active');
      } catch (e) {
        _status('Speech translation error: $e');
        await Future<void>.delayed(const Duration(seconds: 3));
      } finally {
        _speechBusy = false;
      }
    }
  }

  Future<List<Cue>> _transcribe(Duration from, Duration len) async {
    final uri = engine.currentUri!;
    final tmp = await getTemporaryDirectory();
    final out = p.join(tmp.path, 'cap_chunk_${DateTime.now().microsecondsSinceEpoch}.mp3');
    final audioId = int.tryParse(engine.main.state.track.audio.id);
    final r = await Process.run(_ffmpeg, [
      '-hide_banner', '-loglevel', 'error', '-y',
      '-ss', (from.inMilliseconds / 1000).toStringAsFixed(3),
      '-t', '${len.inSeconds}',
      '-i', uri,
      '-map', '0:a:${audioId != null && audioId > 0 ? audioId - 1 : 0}?',
      '-vn', '-ac', '1', '-ar', '16000', '-b:a', '48k', out,
    ]);
    if (r.exitCode != 0) throw Exception('ffmpeg failed: ${r.stderr}');
    try {
      final stt = _stt;
      final key = stt.value(settings, 'key');
      final req = http.MultipartRequest('POST',
          safeServiceUri('${stt.value(settings, 'url').replaceAll(RegExp(r'/+$'), '')}/audio/transcriptions'))
        ..fields['model'] = stt.value(settings, 'model')
        ..fields['response_format'] = 'verbose_json'
        ..fields['timestamp_granularities[]'] = 'segment'
        ..files.add(await http.MultipartFile.fromPath('file', out));
      if (key.isNotEmpty) req.headers['Authorization'] = 'Bearer $key';
      final res = await http.Response.fromStream(await req.send());
      if (res.statusCode != 200) throw Exception('Speech-to-text error ${res.statusCode}: ${res.body}');
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final segs = (j['segments'] as List?) ?? [];
      Duration at(num s) => from + Duration(milliseconds: (s * 1000).round());
      if (segs.isEmpty) {
        final t = (j['text'] as String? ?? '').trim();
        return t.isEmpty ? [] : [Cue(from, from + len, t)];
      }
      return [
        for (final s in segs.cast<Map<String, dynamic>>())
          if ((s['text'] as String).trim().isNotEmpty)
            Cue(at(s['start'] as num), at(s['end'] as num), (s['text'] as String).trim())
      ];
    } finally {
      try {
        await File(out).delete();
      } catch (_) {}
    }
  }

  /// Saves translated cues as an .srt (for reuse or sharing).
  Future<String?> exportSrt() async {
    if (_cues.isEmpty || _done.isEmpty) return null;
    final translated = [
      for (var i = 0; i < _cues.length; i++)
        if (_done[i] != null) Cue(_cues[i].start, _cues[i].end, _done[i]!)
    ];
    final dir = await getApplicationSupportDirectory();
    final name = p.basenameWithoutExtension(engine.currentUri ?? 'video');
    final f = File(p.join(dir.path, 'subtitles', '$name.${target.code}.srt'));
    await f.parent.create(recursive: true);
    await f.writeAsString(toSrt(translated));
    return f.path;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
