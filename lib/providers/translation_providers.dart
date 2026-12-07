import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/languages.dart';
import '../core/settings.dart';
import 'provider_base.dart';

abstract class TranslationProvider extends ServiceProvider {
  /// True for AI models that understand context (better for films).
  bool get isAi;

  /// Translates [lines] into [target]. Must return exactly lines.length items.
  Future<List<String>> translate(List<String> lines, Lang target, CapSettings s,
      {List<String> context = const []});
}

/// Every translation choice. Users can plug in any OpenAI-compatible API via
/// "Custom", so CAP is not tied to one AI vendor.
final translationProviders = <TranslationProvider>[
  MyMemoryProvider(),
  LibreTranslateProvider(),
  SarvamTranslateProvider(),
  ClaudeProvider(),
  OpenAiCompatibleProvider(
    id: 'gemini', name: 'Google Gemini',
    freeTier: 'Free tier with a Google AI Studio key (rate-limited)',
    signupUrl: 'https://aistudio.google.com/apikey',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai', model: 'gemini-2.5-flash'),
  OpenAiCompatibleProvider(
    id: 'groq', name: 'Groq (Llama, open models)',
    freeTier: 'Free tier with a Groq key (rate-limited)',
    signupUrl: 'https://console.groq.com/keys',
    baseUrl: 'https://api.groq.com/openai/v1', model: 'llama-3.3-70b-versatile'),
  OpenAiCompatibleProvider(
    id: 'openrouter', name: 'OpenRouter (hundreds of models)',
    freeTier: 'Some ":free" models cost nothing',
    signupUrl: 'https://openrouter.ai/keys',
    baseUrl: 'https://openrouter.ai/api/v1', model: 'meta-llama/llama-3.3-70b-instruct:free'),
  OpenAiCompatibleProvider(
    id: 'ollama', name: 'Ollama (runs on your PC, offline)',
    freeTier: 'Completely free · runs locally, no internet needed',
    signupUrl: 'https://ollama.com/download',
    baseUrl: 'http://localhost:11434/v1', model: 'llama3.1', keyOptional: true),
  OpenAiCompatibleProvider(
    id: 'openai', name: 'OpenAI',
    freeTier: 'Paid (pay per use)',
    signupUrl: 'https://platform.openai.com/api-keys',
    baseUrl: 'https://api.openai.com/v1', model: 'gpt-4o-mini'),
  OpenAiCompatibleProvider(
    id: 'custom', name: 'Custom (any OpenAI-compatible API)',
    freeTier: 'Bring your own: DeepSeek, Mistral, Together, LM Studio, vLLM…',
    baseUrl: '', model: '', keyOptional: true),
];

TranslationProvider translationProviderById(String id) =>
    translationProviders.firstWhere((p) => p.id == id, orElse: () => translationProviders.first);

// ---------------------------------------------------------------- AI prompt
String _systemPrompt(Lang target) =>
    'You translate film and TV subtitles. Translate each line into natural, '
    'colloquial ${target.name} as people actually speak it, keeping the tone, slang, '
    'humour and emotion of the scene. Keep names as they are (transliterated into '
    '${target.name} script). Keep each line short enough to read on screen. Lines may '
    'be fragments of one sentence; use neighbouring lines as context. Return ONLY a '
    'JSON array of strings, one translation per input line, same order, exactly the '
    'same number of items. No commentary.';

String _userPrompt(List<String> lines, Lang target, List<String> context) {
  final b = StringBuffer();
  if (context.isNotEmpty) {
    b
      ..writeln('Previous lines (context only, do not translate):')
      ..writeln(jsonEncode(context))
      ..writeln();
  }
  b
    ..writeln('Translate these ${lines.length} subtitle lines into ${target.name}:')
    ..writeln(jsonEncode(lines));
  return b.toString();
}

List<String> _parseJsonArray(String text, List<String> originals) {
  final start = text.indexOf('['), end = text.lastIndexOf(']');
  if (start < 0 || end <= start) throw const ProviderException('Unexpected translation format.');
  final arr = (jsonDecode(text.substring(start, end + 1)) as List).map((e) => e.toString()).toList();
  if (arr.length < originals.length) arr.addAll(originals.sublist(arr.length));
  return arr.take(originals.length).toList();
}

/// POST with retries for 429 / 5xx and network errors.
Future<http.Response> _post(Uri url, Map<String, String> headers, Object body,
    {Duration timeout = const Duration(seconds: 90)}) async {
  http.Response? r;
  for (var attempt = 0; attempt < 3; attempt++) {
    try {
      r = await http.post(url, headers: headers, body: body is String ? body : jsonEncode(body)).timeout(timeout);
    } on Exception catch (e) {
      if (attempt == 2) throw ProviderException('Network error: $e');
      await Future<void>.delayed(Duration(seconds: 1 << attempt));
      continue;
    }
    final retry = r.statusCode == 429 || r.statusCode == 529 || r.statusCode >= 500;
    if (!retry) return r;
    await Future<void>.delayed(Duration(seconds: 2 << attempt));
  }
  return r!;
}

String _err(http.Response r) {
  try {
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final e = j is Map ? (j['error'] ?? j['message'] ?? j) : j;
    return 'HTTP ${r.statusCode}: ${e is Map ? (e['message'] ?? e) : e}';
  } catch (_) {
    return 'HTTP ${r.statusCode}';
  }
}

/// Runs a per-line translator with limited parallelism.
Future<List<String>> _perLine(List<String> lines, Future<String> Function(String) one, {int parallel = 4}) async {
  final out = List<String>.filled(lines.length, '');
  var next = 0;
  Future<void> worker() async {
    while (next < lines.length) {
      final i = next++;
      out[i] = lines[i].trim().isEmpty ? '' : await one(lines[i]);
    }
  }

  await Future.wait(List.generate(parallel, (_) => worker()));
  return out;
}

// ================================================================ MyMemory
class MyMemoryProvider extends TranslationProvider {
  @override
  String get id => 'mymemory';
  @override
  String get name => 'MyMemory (free, no key)';
  @override
  String get freeTier => 'Free without signup · 5,000 chars/day, 50,000/day with your e-mail';
  @override
  bool get isAi => false;
  @override
  List<ProviderField> get fields => const [
        ProviderField('email', 'E-mail (optional)', optional: true,
            help: 'Raises the free limit to 50,000 characters/day (about one movie)'),
      ];

  @override
  Future<List<String>> translate(List<String> lines, Lang target, CapSettings s, {List<String> context = const []}) {
    final email = value(s, 'email');
    return _perLine(lines, (line) async {
      final q = line.length > 450 ? line.substring(0, 450) : line;
      final r = await http.get(Uri.https('api.mymemory.translated.net', '/get', {
        'q': q,
        'langpair': 'Autodetect|${target.code}',
        'de': ?(email.isEmpty ? null : email),
      }));
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      if (j['quotaFinished'] == true) {
        throw const ProviderException('MyMemory free daily limit reached. Add your e-mail or pick another service.');
      }
      if (r.statusCode != 200 || (j['responseStatus'] is int && j['responseStatus'] != 200)) {
        throw ProviderException('MyMemory: ${j['responseDetails'] ?? r.statusCode}');
      }
      return ((j['responseData'] as Map)['translatedText'] as String).replaceFirst(RegExp(r'^-\s*'), '');
    }, parallel: 3);
  }
}

// =========================================================== LibreTranslate
class LibreTranslateProvider extends TranslationProvider {
  @override
  String get id => 'libretranslate';
  @override
  String get name => 'LibreTranslate (open source)';
  @override
  String get freeTier => 'Free when self-hosted · public server needs a key';
  @override
  String get signupUrl => 'https://github.com/LibreTranslate/LibreTranslate';
  @override
  bool get isAi => false;
  @override
  List<ProviderField> get fields => const [
        ProviderField('url', 'Server URL', fallback: 'http://localhost:5000', help: 'Your own server, or https://libretranslate.com'),
        ProviderField('key', 'API key', secret: true, optional: true),
      ];

  @override
  Future<List<String>> translate(List<String> lines, Lang target, CapSettings s, {List<String> context = const []}) async {
    final base = value(s, 'url').replaceAll(RegExp(r'/+$'), '');
    final r = await _post(safeServiceUri('$base/translate'), {'Content-Type': 'application/json'}, {
      'q': lines,
      'source': 'auto',
      'target': target.code.split('-').first,
      'format': 'text',
      if (value(s, 'key').isNotEmpty) 'api_key': value(s, 'key'),
    });
    if (r.statusCode != 200) throw ProviderException('LibreTranslate: ${_err(r)}');
    final t = (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['translatedText'];
    final list = t is List ? t.map((e) => e.toString()).toList() : [t.toString()];
    return _parseJsonArray(jsonEncode(list), lines);
  }
}

// ================================================================== Sarvam
class SarvamTranslateProvider extends TranslationProvider {
  @override
  String get id => 'sarvam';
  @override
  String get name => 'Sarvam AI (Indian languages)';
  @override
  String get freeTier => 'Free starter credits · made for Malayalam, Tamil, Hindi & 8 more';
  @override
  String get signupUrl => 'https://dashboard.sarvam.ai';
  @override
  bool get isAi => true;
  @override
  Set<String> get languageCodes => sarvamLanguages;
  @override
  List<ProviderField> get fields => const [ProviderField('key', 'API subscription key', secret: true)];

  @override
  Future<List<String>> translate(List<String> lines, Lang target, CapSettings s, {List<String> context = const []}) {
    if (!supports(target.code)) {
      throw ProviderException('Sarvam does not support ${target.name}.');
    }
    return _perLine(lines, (line) async {
      final r = await _post(Uri.parse('https://api.sarvam.ai/translate'),
          {'Content-Type': 'application/json', 'api-subscription-key': value(s, 'key')}, {
        'input': line.length > 1000 ? line.substring(0, 1000) : line,
        'source_language_code': 'auto',
        'target_language_code': sarvamCode(target.code),
        'model': 'mayura:v1',
        'mode': 'modern-colloquial',
      });
      if (r.statusCode != 200) throw ProviderException('Sarvam: ${_err(r)}');
      return (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['translated_text'] as String;
    });
  }
}

// ================================================================== Claude
class ClaudeProvider extends TranslationProvider {
  @override
  String get id => 'claude';
  @override
  String get name => 'Claude (Anthropic)';
  @override
  String get freeTier => 'Paid (pay per use) · best quality for film dialogue';
  @override
  String get signupUrl => 'https://console.anthropic.com';
  @override
  bool get isAi => true;
  @override
  List<ProviderField> get fields => const [
        ProviderField('key', 'Anthropic API key', secret: true),
        ProviderField('model', 'Model', fallback: 'claude-opus-5-5',
            help: 'claude-opus-5-5 (best), claude-sonnet-5-5, claude-haiku-5-5 (fastest, cheapest)'),
      ];

  static const _fallbackModels = {'claude-opus-5-5', 'claude-opus-5', 'claude-sonnet-5-5', 'claude-fable-5-2', 'claude-fable-5-1'};

  @override
  Future<List<String>> translate(List<String> lines, Lang target, CapSettings s, {List<String> context = const []}) async {
    if (lines.isEmpty) return [];
    final model = value(s, 'model');
    final fallback = _fallbackModels.contains(model);
    final r = await _post(Uri.parse('https://api.anthropic.com/v1/messages'), {
      'content-type': 'application/json',
      'x-api-key': value(s, 'key'),
      'anthropic-version': '2026-10-21',
      if (fallback) 'anthropic-beta': 'server-side-fallback-2026-07-01',
    }, {
      'model': model,
      'max_tokens': 16000,
      'system': _systemPrompt(target),
      'output_config': {'effort': 'low'},
      'messages': [
        {'role': 'user', 'content': _userPrompt(lines, target, context)}
      ],
      if (fallback) 'fallbacks': 'default',
    });
    if (r.statusCode == 401) throw const ProviderException('Anthropic API key is invalid.');
    if (r.statusCode != 200) throw ProviderException('Claude: ${_err(r)}');
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    if (j['stop_reason'] == 'refusal') throw const ProviderException('Claude declined this batch.');
    final text = (j['content'] as List)
        .cast<Map<String, dynamic>>()
        .where((b) => b['type'] == 'text')
        .map((b) => b['text'] as String)
        .join();
    return _parseJsonArray(text, lines);
  }
}

// ======================================================= OpenAI-compatible
class OpenAiCompatibleProvider extends TranslationProvider {
  OpenAiCompatibleProvider({
    required this.id,
    required this.name,
    required this.freeTier,
    required String baseUrl,
    required String model,
    this.signupUrl,
    this.keyOptional = false,
  })  : _baseUrl = baseUrl, // ignore: prefer_initializing_formals
        _model = model; // ignore: prefer_initializing_formals

  @override
  final String id, name, freeTier;
  @override
  final String? signupUrl;
  final bool keyOptional;
  final String _baseUrl, _model;

  @override
  bool get isAi => true;

  @override
  List<ProviderField> get fields => [
        ProviderField('url', 'API base URL', fallback: _baseUrl, hint: 'https://…/v1'),
        ProviderField('key', 'API key', secret: true, optional: keyOptional),
        ProviderField('model', 'Model', fallback: _model),
      ];

  @override
  Future<List<String>> translate(List<String> lines, Lang target, CapSettings s, {List<String> context = const []}) async {
    if (lines.isEmpty) return [];
    final base = value(s, 'url').replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) throw ProviderException('$name: set the API base URL in Online services.');
    final key = value(s, 'key');
    final r = await _post(safeServiceUri('$base/chat/completions'), {
      'Content-Type': 'application/json',
      if (key.isNotEmpty) 'Authorization': 'Bearer $key',
    }, {
      'model': value(s, 'model'),
      'messages': [
        {'role': 'system', 'content': _systemPrompt(target)},
        {'role': 'user', 'content': _userPrompt(lines, target, context)},
      ],
    }, timeout: const Duration(seconds: 180));
    if (r.statusCode != 200) throw ProviderException('$name: ${_err(r)}');
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    final content = ((j['choices'] as List).first as Map)['message']['content'];
    final text = content is String ? content : (content as List).map((c) => (c as Map)['text'] ?? '').join();
    return _parseJsonArray(text, lines);
  }
}
