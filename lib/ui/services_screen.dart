import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/languages.dart';
import '../providers/provider_base.dart';
import '../providers/stt_providers.dart';
import '../providers/subtitle_providers.dart';
import '../providers/translation_providers.dart';

/// "Online services": pick and configure every API CAP uses. Free options
/// are listed first; any OpenAI-compatible API can be plugged in.
class ServicesScreen extends StatelessWidget {
  const ServicesScreen({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      initialIndex: initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Online services'),
          bottom: const TabBar(isScrollable: true, tabs: [
            Tab(icon: Icon(Icons.subtitles_outlined), text: 'Subtitles'),
            Tab(icon: Icon(Icons.translate), text: 'Translation'),
            Tab(icon: Icon(Icons.hearing_outlined), text: 'Speech-to-text'),
          ]),
        ),
        body: ListenableBuilder(
          listenable: Cap.settings,
          builder: (context, _) => TabBarView(children: [
            _SubtitlesTab(),
            _ChoiceTab<TranslationProvider>(
              intro: 'Translates subtitles (or speech) into your language. Free options '
                  'need no key or run on your own PC; AI options give the most natural dialogue.',
              providers: translationProviders,
              selected: Cap.settings.translationProvider,
              onSelect: (id) => Cap.settings.translationProvider = id,
              showTarget: true,
              test: (prov) async {
                final out = await prov.translate(['Where are you going? Wait for me!'],
                    langByCode(Cap.settings.targetLanguage), Cap.settings);
                return out.first;
              },
            ),
            _ChoiceTab<SttProvider>(
              intro: 'Only needed for videos with no subtitles at all (desktop, needs ffmpeg). '
                  'The speech is turned into text, then translated.',
              providers: sttProviders,
              selected: Cap.settings.sttProvider,
              onSelect: (id) => Cap.settings.sttProvider = id,
            ),
          ]),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ subtitles
class _SubtitlesTab extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final s = Cap.settings;
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text(
        'Cap searches every enabled source at once. All have a free tier. '
        'Search languages are chosen in the search window.',
        style: TextStyle(color: Colors.white70),
      ),
      const SizedBox(height: 8),
      for (final p in subtitleProviders)
        _ProviderCard(
          provider: p,
          leading: Switch(
            value: s.flag('${p.id}.enabled', true),
            onChanged: (v) => s.setFlag('${p.id}.enabled', v),
          ),
        ),
    ]);
  }
}

// ------------------------------------------------------- single choice
class _ChoiceTab<T extends ServiceProvider> extends StatelessWidget {
  const _ChoiceTab({
    required this.intro,
    required this.providers,
    required this.selected,
    required this.onSelect,
    this.showTarget = false,
    this.test,
    this.extra,
  });

  final String intro;
  final List<T> providers;
  final String selected;
  final ValueChanged<String> onSelect;
  final bool showTarget;
  final Future<String> Function(T)? test;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final target = langByCode(Cap.settings.targetLanguage);
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(intro, style: const TextStyle(color: Colors.white70)),
      if (showTarget) ...[
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: target.code,
          decoration: const InputDecoration(labelText: 'Language to translate / speak in'),
          items: [for (final l in languages) DropdownMenuItem(value: l.code, child: Text(l.label))],
          onChanged: (v) => Cap.settings.targetLanguage = v!,
        ),
      ],
      ?extra,
      const SizedBox(height: 8),
      RadioGroup<String>(
        groupValue: selected,
        onChanged: (v) => onSelect(v!),
        child: Column(children: [
          for (final p in providers)
            _ProviderCard(
              provider: p,
              leading: Radio<String>(value: p.id),
              unsupported: showTarget && !p.supports(target.code) ? target.name : null,
              test: test == null ? null : () => test!(p),
              highlighted: p.id == selected,
            ),
        ]),
      ),
    ]);
  }
}

// ------------------------------------------------------------ one card
class _ProviderCard extends StatefulWidget {
  const _ProviderCard({required this.provider, this.leading, this.unsupported, this.test, this.highlighted = false});

  final ServiceProvider provider;
  final Widget? leading;
  final String? unsupported;
  final Future<String> Function()? test;
  final bool highlighted;

  @override
  State<_ProviderCard> createState() => _ProviderCardState();
}

class _ProviderCardState extends State<_ProviderCard> {
  bool _expanded = false;
  String? _testResult;
  bool _testing = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.provider;
    final s = Cap.settings;
    final free = p.freeTier.toLowerCase().contains('free');
    final langs = p.languageCodes;
    final configured = p.isConfigured(s);
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: widget.highlighted ? context.accent : Colors.transparent, width: 1.5),
      ),
      child: Column(children: [
        ListTile(
          leading: widget.leading,
          title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 4, children: [
              _badge(p.freeTier, free ? Colors.greenAccent : Colors.amberAccent),
              _badge(configured ? 'Ready' : 'Needs setup', configured ? Colors.lightBlueAccent : Colors.white38),
              if (widget.unsupported != null) _badge('No ${widget.unsupported}', Colors.redAccent),
            ]),
            const SizedBox(height: 4),
            Text(
              langs == null
                  ? 'Languages: all major languages'
                  : 'Languages (${langs.length}): ${langs.map((c) => langByCode(c).name).take(14).join(', ')}${langs.length > 14 ? '…' : ''}',
              style: const TextStyle(fontSize: 12, color: Colors.white54),
            ),
          ]),
          trailing: IconButton(
            icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
            onPressed: () => setState(() => _expanded = !_expanded),
          ),
          onTap: () => setState(() => _expanded = !_expanded),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final f in p.fields) _FieldBox(provider: p, field: f),
              if (p.fields.isEmpty) const Text('Nothing to set up.', style: TextStyle(color: Colors.white54)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                if (p.signupUrl != null)
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(Uri.parse(p.signupUrl!), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: Text(free ? 'Get free key' : 'Get key'),
                  ),
                if (widget.test != null)
                  FilledButton.tonalIcon(
                    onPressed: _testing
                        ? null
                        : () async {
                            setState(() => _testing = true);
                            try {
                              final r = await widget.test!();
                              setState(() => _testResult = '✓ $r');
                            } catch (e) {
                              setState(() => _testResult = '✗ $e');
                            } finally {
                              if (mounted) setState(() => _testing = false);
                            }
                          },
                    icon: const Icon(Icons.play_arrow, size: 16),
                    label: Text(_testing ? 'Testing…' : 'Test'),
                  ),
              ]),
              if (_testResult != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SelectableText(_testResult!,
                      style: TextStyle(
                        color: _testResult!.startsWith('✓') ? Colors.greenAccent : Colors.redAccent,
                        fontFamilyFallback: const ['Nirmala UI', 'Noto Sans Malayalam'],
                      )),
                ),
            ]),
          ),
      ]),
    );
  }

  Widget _badge(String text, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          border: Border.all(color: c.withValues(alpha: .6)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text, style: TextStyle(color: c, fontSize: 11)),
      );
}

class _FieldBox extends StatefulWidget {
  const _FieldBox({required this.provider, required this.field});

  final ServiceProvider provider;
  final ProviderField field;

  @override
  State<_FieldBox> createState() => _FieldBoxState();
}

class _FieldBoxState extends State<_FieldBox> {
  late final _c = TextEditingController(text: widget.provider.value(Cap.settings, widget.field.key));
  late bool _hidden = widget.field.secret;

  @override
  Widget build(BuildContext context) {
    final f = widget.field;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: TextField(
        controller: _c,
        obscureText: _hidden,
        decoration: InputDecoration(
          labelText: f.optional ? '${f.label} (optional)' : f.label,
          hintText: f.hint,
          helperText: f.help,
          helperMaxLines: 3,
          suffixIcon: f.secret
              ? IconButton(
                  icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _hidden = !_hidden),
                )
              : null,
        ),
        onChanged: (v) => Cap.settings.set('${widget.provider.id}.${f.key}', v),
      ),
    );
  }
}
