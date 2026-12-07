import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/settings.dart';
import 'provider_base.dart';

const _ua = 'CoupleAudioPair v0.2';

class SubtitleQuery {
  SubtitleQuery({required this.title, required this.languages, this.year, this.imdbId, this.moviehash, this.season, this.episode});

  final String title;
  final List<String> languages; // ISO codes, e.g. ["ml","en"]
  final int? year;
  String? imdbId; // "tt1234567"; resolved lazily for providers that need it
  final String? moviehash;
  final int? season, episode;
}

class SubtitleResult {
  SubtitleResult({
    required this.provider,
    required this.language,
    required this.release,
    this.downloads = 0,
    this.hashMatch = false,
    this.hearingImpaired = false,
    this.machine = false,
    required this.fetch,
  });

  final SubtitleProvider provider;
  final String language; // ISO code
  final String release;
  final int downloads;
  final bool hashMatch, hearingImpaired, machine;

  /// Downloads the subtitle and returns a local file path.
  final Future<String> Function() fetch;
}

abstract class SubtitleProvider extends ServiceProvider {
  Future<List<SubtitleResult>> search(SubtitleQuery q, CapSettings s);
}

/// All subtitle sources, in display order.
final subtitleProviders = <SubtitleProvider>[
  FreeSubtitlesProvider(),
  OpenSubtitlesProvider(),
  SubDlProvider(),
  WyzieProvider(),
];

// ----------------------------------------------------------------- helpers
Future<File> _subtitleFile(String name) async {
  final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'subtitles'));
  await dir.create(recursive: true);
  return File(p.join(dir.path, safeFileName(name)));
}

/// File name from a server: no folders, control characters or leading dots.
String safeFileName(String name) {
  var safe = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
      .replaceAll(RegExp(r'^\.+'), '');
  if (safe.isEmpty) safe = 'subtitle.srt';
  if (safe.length > 120) safe = safe.substring(safe.length - 120);
  return safe;
}

/// Subtitles are small text files; anything bigger is refused (zip bombs).
const _maxSubtitleBytes = 15 * 1024 * 1024;

/// Saves a downloaded subtitle; unpacks it first if the server sent a zip.
Future<String> _saveSubtitle(Uint8List bytes, String nameHint) async {
  if (bytes.length > _maxSubtitleBytes) {
    throw const ProviderException('The download is too large to be a subtitle file.');
  }
  final isZip = bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
  if (isZip) {
    final archive = ZipDecoder().decodeBytes(bytes);
    for (final f in archive.files) {
      final n = f.name.toLowerCase();
      if (f.isFile && !n.contains('__macosx') && RegExp(r'\.(srt|ass|ssa|vtt|sub)$').hasMatch(n)) {
        if (f.size > _maxSubtitleBytes) {
          throw const ProviderException('The subtitle inside the download is too large.');
        }
        final out = await _subtitleFile(p.basename(f.name));
        await out.writeAsBytes(f.content as List<int>);
        return out.path;
      }
    }
    throw const ProviderException('The download did not contain a subtitle file.');
  }
  final out = await _subtitleFile(nameHint);
  await out.writeAsBytes(bytes);
  return out.path;
}

/// Free, keyless IMDb-ID lookup through Wikidata (needed by Wyzie).
Future<String?> lookupImdbId(String title, {int? year}) async {
  final h = {'User-Agent': _ua};
  final search = await http.get(
      Uri.https('www.wikidata.org', '/w/api.php', {
        'action': 'wbsearchentities', 'search': title, 'language': 'en',
        'type': 'item', 'limit': '7', 'format': 'json',
      }),
      headers: h);
  if (search.statusCode != 200) return null;
  final hits = ((jsonDecode(search.body) as Map)['search'] as List).cast<Map<String, dynamic>>();
  if (hits.isEmpty) return null;
  // Prefer items described as films / series, and the right year.
  hits.sort((a, b) => _score(b, year).compareTo(_score(a, year)));
  final ids = hits.map((e) => e['id']).join('|');
  final ent = await http.get(
      Uri.https('www.wikidata.org', '/w/api.php',
          {'action': 'wbgetentities', 'ids': ids, 'props': 'claims', 'format': 'json'}),
      headers: h);
  if (ent.statusCode != 200) return null;
  final entities = (jsonDecode(ent.body) as Map)['entities'] as Map<String, dynamic>;
  for (final hit in hits) {
    final claims = (entities[hit['id']] as Map?)?['claims'] as Map?;
    final p345 = claims?['P345'] as List?;
    String? v;
    if (p345 != null && p345.isNotEmpty) {
      final dv = ((p345.first as Map)['mainsnak'] as Map)['datavalue'] as Map?;
      v = dv?['value'] as String?;
    }
    if (v != null && v.startsWith('tt')) return v;
  }
  return null;
}

int _score(Map<String, dynamic> hit, int? year) {
  final d = (hit['description'] as String? ?? '').toLowerCase();
  var s = 0;
  if (d.contains('film') || d.contains('movie')) s += 3;
  if (d.contains('series') || d.contains('show')) s += 2;
  if (d.contains('album') || d.contains('song') || d.contains('article')) s -= 3;
  if (year != null && d.contains('$year')) s += 4;
  return s;
}

// ======================================================= Free (no key needed)
/// OpenSubtitles' public catalogue through the free Stremio add-on: no key,
/// no account and no daily download limit. It finds the film's IMDb id via
/// Wikidata, so it works straight after installing Cap.
class FreeSubtitlesProvider extends SubtitleProvider {
  @override
  String get id => 'osfree';
  @override
  String get name => 'OpenSubtitles (free, no key)';
  @override
  String get freeTier => 'Free · no key or account · works out of the box';

  static const _base = 'https://opensubtitles-v3.strem.io';

  /// Cap's language codes → the 3-letter codes this service uses.
  static const _to3 = {
    'ml': 'mal', 'en': 'eng', 'ta': 'tam', 'hi': 'hin', 'te': 'tel', 'kn': 'kan', 'bn': 'ben',
    'mr': 'mar', 'gu': 'guj', 'pa': 'pan', 'or': 'ori', 'ur': 'urd', 'si': 'sin', 'ne': 'nep',
    'ar': 'ara', 'fa': 'fas', 'he': 'heb', 'tr': 'tur', 'es': 'spa', 'fr': 'fra', 'de': 'deu',
    'it': 'ita', 'pt': 'por', 'pt-BR': 'pob', 'nl': 'nld', 'pl': 'pol', 'ru': 'rus', 'uk': 'ukr',
    'el': 'ell', 'ro': 'ron', 'hu': 'hun', 'cs': 'ces', 'sv': 'swe', 'da': 'dan', 'no': 'nor',
    'fi': 'fin', 'zh': 'zho', 'zh-TW': 'zht', 'ja': 'jpn', 'ko': 'kor', 'th': 'tha', 'vi': 'vie',
    'id': 'ind', 'ms': 'msa', 'tl': 'tgl', 'sw': 'swa',
  };

  /// Older spellings of the same languages that also appear in results.
  static const _aliases = {
    'ger': 'de', 'fre': 'fr', 'gre': 'el', 'chi': 'zh', 'per': 'fa', 'dut': 'nl', 'rum': 'ro',
    'cze': 'cs', 'may': 'ms', 'zhe': 'zh', 'nob': 'no', 'nno': 'no', 'fil': 'tl', 'spn': 'es',
  };

  static String? _from3(String c) {
    for (final e in _to3.entries) {
      if (e.value == c) return e.key;
    }
    return _aliases[c];
  }

  @override
  Set<String> get languageCodes => _to3.keys.toSet();

  @override
  Future<List<SubtitleResult>> search(SubtitleQuery q, CapSettings s) async {
    q.imdbId ??= await lookupImdbId(q.title, year: q.year);
    if (q.imdbId == null) {
      throw ProviderException('Free subtitles: could not find "${q.title}". '
          'Type the exact film name with its year, e.g. "Drishyam 2013".');
    }
    final wanted = q.languages.where(supports).toSet();
    if (wanted.isEmpty) return [];
    final path = q.season != null
        ? '/subtitles/series/${q.imdbId}:${q.season}:${q.episode ?? 1}.json'
        : '/subtitles/movie/${q.imdbId}.json';
    final r = await http.get(Uri.parse('$_base$path'), headers: {'User-Agent': _ua})
        .timeout(const Duration(seconds: 25));
    if (r.statusCode != 200) throw ProviderException('Free subtitles: HTTP ${r.statusCode}');
    final list = ((jsonDecode(r.body) as Map)['subtitles'] as List? ?? []).cast<Map<String, dynamic>>();
    final out = <SubtitleResult>[];
    final seen = <String>{};
    for (final x in list) {
      final lang = _from3((x['lang'] ?? '').toString());
      final url = x['url'] as String?;
      if (lang == null || url == null || !wanted.contains(lang) || !seen.add(url)) continue;
      final file = (x['subtitleFileName'] ?? '').toString();
      final release = (x['movieReleaseName'] ?? '').toString();
      out.add(SubtitleResult(
        provider: this,
        language: lang,
        release: file.isNotEmpty ? file : release,
        hearingImpaired: RegExp(r'(\bsdh\b|[._ -]hi[._ -]|\bcc\b)', caseSensitive: false).hasMatch(file),
        fetch: () async {
          final res = await http.get(safeServiceUri(url), headers: {'User-Agent': _ua})
              .timeout(const Duration(seconds: 40));
          if (res.statusCode != 200) throw ProviderException('Free subtitles: download failed (${res.statusCode})');
          return _saveSubtitle(res.bodyBytes, '${lang}_${file.isNotEmpty ? file : '${x['id']}.srt'}');
        },
      ));
    }
    return out;
  }
}

// ============================================================ OpenSubtitles
class OpenSubtitlesProvider extends SubtitleProvider {
  @override
  String get id => 'opensubtitles';
  @override
  String get name => 'OpenSubtitles.com';
  @override
  String get freeTier => 'Free API key · 5 downloads/day (20 with a free account)';
  @override
  String get signupUrl => 'https://www.opensubtitles.com/en/consumers';
  @override
  List<ProviderField> get fields => const [
        ProviderField('key', 'API key', secret: true),
        ProviderField('user', 'Username', optional: true, help: 'Optional: raises the daily download limit'),
        ProviderField('pass', 'Password', secret: true, optional: true),
      ];

  static const _base = 'https://api.opensubtitles.com/api/v1';
  String? _token;

  Map<String, String> _h(CapSettings s) => {
        'Api-Key': value(s, 'key'),
        'User-Agent': _ua,
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  @override
  Future<List<SubtitleResult>> search(SubtitleQuery q, CapSettings s) async {
    final params = <String, String>{
      // OpenSubtitles wants pt-br / zh-tw style lowercase codes.
      'languages': q.languages.map((l) => l.toLowerCase()).join(','),
      'moviehash': ?q.moviehash,
      if (q.imdbId != null) 'imdb_id': q.imdbId!.replaceFirst('tt', ''),
      if (q.imdbId == null) 'query': q.title,
      if (q.year != null && q.imdbId == null) 'year': '${q.year}',
      if (q.season != null) 'season_number': '${q.season}',
      if (q.episode != null) 'episode_number': '${q.episode}',
    };
    final r = await http.get(Uri.parse('$_base/subtitles').replace(queryParameters: params), headers: _h(s));
    if (r.statusCode != 200) throw ProviderException('OpenSubtitles: HTTP ${r.statusCode}');
    final data = (jsonDecode(r.body) as Map<String, dynamic>)['data'] as List? ?? [];
    final out = <SubtitleResult>[];
    for (final item in data) {
      final a = (item as Map<String, dynamic>)['attributes'] as Map<String, dynamic>;
      final files = a['files'] as List? ?? [];
      if (files.isEmpty) continue;
      final fileId = (files.first as Map<String, dynamic>)['file_id'] as int;
      final fd = a['feature_details'] as Map<String, dynamic>? ?? {};
      q.imdbId ??= fd['imdb_id'] == null ? null : 'tt${fd['imdb_id'].toString().padLeft(7, '0')}';
      out.add(SubtitleResult(
        provider: this,
        language: a['language'] as String? ?? '?',
        release: (a['release'] as String?)?.isNotEmpty == true ? a['release'] as String : (fd['title'] ?? '').toString(),
        downloads: a['download_count'] as int? ?? 0,
        hashMatch: a['moviehash_match'] as bool? ?? false,
        hearingImpaired: a['hearing_impaired'] as bool? ?? false,
        machine: (a['ai_translated'] as bool? ?? false) || (a['machine_translated'] as bool? ?? false),
        fetch: () => _download(fileId, a['language'] as String? ?? 'xx', s),
      ));
    }
    return out;
  }

  Future<String> _download(int fileId, String lang, CapSettings s) async {
    final user = value(s, 'user'), pass = value(s, 'pass');
    if (_token == null && user.isNotEmpty && pass.isNotEmpty) {
      final r = await http.post(Uri.parse('$_base/login'), headers: _h(s), body: jsonEncode({'username': user, 'password': pass}));
      if (r.statusCode == 200) _token = (jsonDecode(r.body) as Map)['token'] as String?;
    }
    final r = await http.post(Uri.parse('$_base/download'), headers: _h(s), body: jsonEncode({'file_id': fileId}));
    if (r.statusCode != 200) {
      throw ProviderException('OpenSubtitles download failed (${r.statusCode}): ${_msg(r.body)}');
    }
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final file = await http.get(safeServiceUri(j['link'] as String));
    return _saveSubtitle(file.bodyBytes, '${lang}_${j['file_name'] ?? '$fileId.srt'}');
  }
}

String _msg(String body) {
  try {
    final j = jsonDecode(body) as Map<String, dynamic>;
    return (j['message'] ?? j['error'] ?? j['errors'] ?? body).toString();
  } catch (_) {
    return body.length > 160 ? body.substring(0, 160) : body;
  }
}

// ==================================================================== SubDL
class SubDlProvider extends SubtitleProvider {
  @override
  String get id => 'subdl';
  @override
  String get name => 'SubDL';
  @override
  String get freeTier => 'Free API key (from your SubDL profile) · daily quota';
  @override
  String get signupUrl => 'https://subdl.com/panel/api';
  @override
  List<ProviderField> get fields => const [ProviderField('key', 'API key', secret: true)];

  /// SubDL language codes (uppercase), from its published code list.
  static const _codes = {
    'ar', 'da', 'nl', 'en', 'fa', 'fi', 'fr', 'id', 'it', 'no', 'ro', 'es', 'sv', 'vi', 'sq', 'az', 'be',
    'bn', 'bs', 'bg', 'my', 'ca', 'zh', 'hr', 'cs', 'eo', 'et', 'ka', 'de', 'el', 'he', 'hi', 'hu', 'is',
    'ja', 'ko', 'ku', 'lv', 'lt', 'mk', 'ms', 'ml', 'pl', 'pt', 'ru', 'sr', 'si', 'sk', 'sl', 'tl', 'ta',
    'te', 'th', 'tr', 'uk', 'ur', 'hy', 'kk', 'ky', 'km', 'kn', 'mn', 'eu', 'gl', 'ga', 'jv', 'su',
    'pt-BR', 'zh-TW',
  };

  @override
  Set<String> get languageCodes => _codes;

  static String _toSubdl(String c) => switch (c) { 'pt-BR' => 'BR_PT', 'zh-TW' => 'ZH_BG', _ => c.toUpperCase() };
  static String _fromSubdl(String c) => switch (c) { 'BR_PT' => 'pt-BR', 'ZH_BG' => 'zh-TW', _ => c.toLowerCase() };

  @override
  Future<List<SubtitleResult>> search(SubtitleQuery q, CapSettings s) async {
    final langs = q.languages.where(supports).map(_toSubdl).toList();
    if (langs.isEmpty) return [];
    final params = {
      'api_key': value(s, 'key'),
      'languages': langs.join(','),
      'subs_per_page': '30',
      'releases': '1',
      'hi': '1',
      if (q.imdbId != null) 'imdb_id': q.imdbId! else 'film_name': q.title,
      if (q.year != null && q.imdbId == null) 'year': '${q.year}',
      if (q.season != null) ...{'type': 'tv', 'season_number': '${q.season}', 'episode_number': '${q.episode ?? 1}'},
    };
    final r = await http.get(Uri.https('api.subdl.com', '/api/v1/subtitles', params), headers: {'User-Agent': _ua});
    if (r.statusCode != 200) throw ProviderException('SubDL: HTTP ${r.statusCode} ${_msg(r.body)}');
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    if (j['status'] == false) throw ProviderException('SubDL: ${j['error'] ?? 'request failed'}');
    final subs = (j['subtitles'] as List? ?? []).cast<Map<String, dynamic>>();
    return [
      for (final x in subs)
        if (x['url'] != null)
          SubtitleResult(
            provider: this,
            language: _fromSubdl((x['language'] ?? x['lang'] ?? '').toString()),
            release: (x['release_name'] ?? (x['releases'] is List && (x['releases'] as List).isNotEmpty ? (x['releases'] as List).first : x['name']) ?? '').toString(),
            hearingImpaired: x['hi'] == true,
            machine: x['ai_translated'] == true,
            fetch: () async {
              final url = Uri.parse('https://dl.subdl.com').resolve(x['url'] as String);
              final res = await http.get(url, headers: {'User-Agent': _ua});
              if (res.statusCode != 200) throw ProviderException('SubDL download failed (${res.statusCode})');
              return _saveSubtitle(res.bodyBytes, 'subdl_${x['name'] ?? DateTime.now().millisecondsSinceEpoch}.srt');
            },
          ),
    ];
  }
}

// ==================================================================== Wyzie
class WyzieProvider extends SubtitleProvider {
  @override
  String get id => 'wyzie';
  @override
  String get name => 'Wyzie Subs';
  @override
  String get freeTier => 'Free key · 1,000 requests/day (aggregates several sources)';
  @override
  String get signupUrl => 'https://sub.wyzie.io/redeem';
  @override
  List<ProviderField> get fields => const [ProviderField('key', 'API key', secret: true, hint: 'wyzie-…')];

  @override
  Future<List<SubtitleResult>> search(SubtitleQuery q, CapSettings s) async {
    q.imdbId ??= await lookupImdbId(q.title, year: q.year);
    if (q.imdbId == null) {
      throw const ProviderException('Wyzie: could not identify the movie. Try a more exact title with year.');
    }
    final params = {
      'id': q.imdbId!,
      'language': q.languages.join(','),
      'format': 'srt',
      'key': value(s, 'key'),
      if (q.season != null) ...{'season': '${q.season}', 'episode': '${q.episode ?? 1}'},
    };
    final r = await http.get(Uri.https('sub.wyzie.io', '/search', params), headers: {'User-Agent': _ua});
    if (r.statusCode == 429) throw const ProviderException('Wyzie: daily limit reached');
    if (r.statusCode != 200) throw ProviderException('Wyzie: HTTP ${r.statusCode} ${_msg(r.body)}');
    final body = jsonDecode(r.body);
    final list = (body is List ? body : (body as Map)['results'] ?? (body)['data'] ?? []) as List;
    return [
      for (final x in list.cast<Map<String, dynamic>>())
        SubtitleResult(
          provider: this,
          language: (x['language'] ?? '?').toString(),
          release: (x['release'] ?? x['fileName'] ?? x['display'] ?? '').toString(),
          downloads: (x['downloadCount'] as num?)?.toInt() ?? 0,
          hearingImpaired: x['isHearingImpaired'] == true,
          machine: x['machine'] == true || x['ai'] == true,
          fetch: () async {
            final res = await http.get(safeServiceUri(x['url'] as String), headers: {'User-Agent': _ua});
            if (res.statusCode != 200) throw ProviderException('Wyzie download failed (${res.statusCode})');
            return _saveSubtitle(res.bodyBytes, 'wyzie_${x['id'] ?? DateTime.now().millisecondsSinceEpoch}.srt');
          },
        ),
    ];
  }
}

/// The OpenSubtitles file hash: size + 64-bit sums of the first and last 64 KiB.
Future<String?> computeMovieHash(String path) async {
  final f = File(path);
  if (!await f.exists()) return null;
  final size = await f.length();
  if (size < 131072) return null;
  const chunk = 65536;
  final raf = await f.open();
  try {
    var sum = BigInt.from(size);
    final mask = (BigInt.one << 64) - BigInt.one;
    Future<void> add(int offset) async {
      await raf.setPosition(offset);
      final bytes = await raf.read(chunk);
      final bd = bytes.buffer.asByteData(bytes.offsetInBytes, bytes.length);
      for (var i = 0; i + 8 <= bytes.length; i += 8) {
        sum = (sum + BigInt.from(bd.getUint64(i, Endian.little)).toUnsigned(64)) & mask;
      }
    }

    await add(0);
    await add(size - chunk);
    return sum.toRadixString(16).padLeft(16, '0');
  } finally {
    await raf.close();
  }
}
