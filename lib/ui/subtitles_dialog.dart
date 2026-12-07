import 'dart:io';

import 'package:flutter/material.dart';

import '../app.dart';
import '../core/languages.dart';
import '../providers/subtitle_providers.dart';
import '../core/names.dart';
import 'services_screen.dart';
import 'tracks_menu.dart';

Future<void> showSubtitlesDialog(BuildContext context) => showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (_) => const SubtitlesDialog(),
    );

/// Turns "The.Movie.2019.1080p.BluRay.x264.mkv" into "The Movie 2019".
String guessTitle(String uri) {
  var name = displayName(uri, withExtension: false);
  name = name.replaceAll(RegExp(r'[._]'), ' ');
  final cut = RegExp(r'\b(19|20)\d{2}\b|\b(480p|720p|1080p|2160p|4k|bluray|webrip|web-dl|hdrip|x264|x265|hevc)\b',
          caseSensitive: false)
      .firstMatch(name);
  if (cut != null) {
    final year = RegExp(r'^(19|20)\d{2}$').hasMatch(cut.group(0)!) ? ' ${cut.group(0)}' : '';
    name = name.substring(0, cut.start) + year;
  }
  return name.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Splits "Premam 2015" into title + year.
({String title, int? year}) splitYear(String q) {
  final m = RegExp(r'^(.*?)\s*\(?((?:19|20)\d{2})\)?$').firstMatch(q.trim());
  if (m == null) return (title: q.trim(), year: null);
  return (title: m.group(1)!.trim(), year: int.parse(m.group(2)!));
}

class SubtitlesDialog extends StatefulWidget {
  const SubtitlesDialog({super.key});

  @override
  State<SubtitlesDialog> createState() => _SubtitlesDialogState();
}

class _SubtitlesDialogState extends State<SubtitlesDialog> {
  late final _query = TextEditingController(text: guessTitle(Cap.engine.currentUri ?? ''));
  late final Set<String> _langs = Cap.settings.subtitleLanguages.split(',').where((x) => x.isNotEmpty).toSet();
  bool _busy = false;
  final List<String> _errors = [];
  List<SubtitleResult> _results = [];
  SubtitleResult? _downloading;

  List<SubtitleProvider> get _active => subtitleProviders
      .where((p) => Cap.settings.flag('${p.id}.enabled', true) && p.isConfigured(Cap.settings))
      .toList();

  @override
  void initState() {
    super.initState();
    if (Cap.engine.hasMedia && _active.isNotEmpty) _search();
  }

  Future<void> _search() async {
    final active = _active;
    if (active.isEmpty || _langs.isEmpty) return;
    setState(() {
      _busy = true;
      _errors.clear();
      _results = [];
    });
    Cap.settings.subtitleLanguages = _langs.join(',');
    final uri = Cap.engine.currentUri;
    String? hash;
    if (uri != null && File(uri).existsSync()) hash = await computeMovieHash(uri);
    final ty = splitYear(_query.text);
    final q = SubtitleQuery(title: ty.title, year: ty.year, languages: _langs.toList(), moviehash: hash);
    // Run sources one after another so later ones can reuse the IMDb id
    // the earlier ones discovered.
    for (final prov in active) {
      try {
        final r = await prov.search(q, Cap.settings);
        if (!mounted) return;
        setState(() => _results = [..._results, ...r]..sort(_rank));
      } catch (e) {
        if (mounted) setState(() => _errors.add(e.toString()));
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  int _rank(SubtitleResult a, SubtitleResult b) {
    if (a.hashMatch != b.hashMatch) return a.hashMatch ? -1 : 1;
    final la = _langs.toList().indexOf(a.language), lb = _langs.toList().indexOf(b.language);
    if (la != lb) return (la < 0 ? 99 : la).compareTo(lb < 0 ? 99 : lb);
    if (a.machine != b.machine) return a.machine ? 1 : -1;
    return b.downloads.compareTo(a.downloads);
  }

  Future<void> _download(SubtitleResult s) async {
    setState(() => _downloading = s);
    try {
      final path = await s.fetch();
      await loadSubtitleFile(path, title: '${s.language.toUpperCase()} · ${s.release}');
      if (mounted) Navigator.pop(context);
    } catch (e) {
      setState(() => _errors.add(e.toString()));
    } finally {
      if (mounted) setState(() => _downloading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _active;
    return AlertDialog(
      title: const Text('Find subtitles online'),
      content: SizedBox(
        width: 700,
        height: 540,
        child: Column(children: [
          if (active.isEmpty)
            Card(
              child: ListTile(
                leading: const Icon(Icons.key),
                title: const Text('Set up a free subtitle source first'),
                subtitle: const Text('OpenSubtitles, SubDL and Wyzie each give a free key.'),
                trailing: FilledButton(
                  onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ServicesScreen()))
                      .then((_) => setState(() {})),
                  child: const Text('Set up'),
                ),
              ),
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: Text('Searching: ${active.map((p) => p.name).join(' · ')}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _query,
                decoration: const InputDecoration(labelText: 'Movie / show title (add year for accuracy)'),
                onSubmitted: (_) => _search(),
              ),
            ),
            IconButton.filled(onPressed: _busy ? null : _search, icon: const Icon(Icons.search)),
          ]),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final l in languages)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: Text(l.native),
                    tooltip: l.name,
                    selected: _langs.contains(l.code),
                    onSelected: (v) => setState(() => v ? _langs.add(l.code) : _langs.remove(l.code)),
                  ),
                ),
            ]),
          ),
          if (_busy) const LinearProgressIndicator(),
          for (final e in _errors)
            Text(e, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
          Expanded(
            child: _results.isEmpty && !_busy
                ? const Center(child: Text('No results yet', style: TextStyle(color: Colors.white38)))
                : ListView.builder(
                    itemCount: _results.length,
                    itemBuilder: (_, i) {
                      final s = _results[i];
                      final l = langByCode(s.language);
                      return ListTile(
                        leading: CircleAvatar(child: Text(s.language.toUpperCase(), style: const TextStyle(fontSize: 11))),
                        title: Text(s.release.isEmpty ? '(no release name)' : s.release,
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text([
                          l.name,
                          s.provider.name,
                          if (s.hashMatch) '✓ exact match for your file',
                          if (s.downloads > 0) '${s.downloads} downloads',
                          if (s.hearingImpaired) 'SDH',
                          if (s.machine) 'machine-translated',
                        ].join(' · ')),
                        trailing: identical(_downloading, s)
                            ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.download),
                        onTap: _downloading == null ? () => _download(s) : null,
                      );
                    },
                  ),
          ),
          Text(
            'No ${langByCode(Cap.settings.targetLanguage).name} subtitles? Download English and press Y: '
            'Cap translates them with your chosen translation service.',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}
