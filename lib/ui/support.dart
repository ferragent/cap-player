import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';

/// Where feedback and support go. Leave a link empty to hide its button.
class CapLinks {
  static const repo = 'https://github.com/ferragent/cap-player';
  static const githubFeedback = '$repo/issues/new?template=feedback.yml';
  static const discussions = '$repo/discussions';

  /// Google Form for feedback without a GitHub account ('' = not set up yet).
  static const googleForm = '';

  /// Buy Me a Coffee page, e.g. https://buymeacoffee.com/yourname ('' = not set up yet).
  static const buyMeACoffee = '';

  /// Google Play only allows tips through its own billing, so the Play Store
  /// build (flutter build appbundle --dart-define=CAP_STORE=play) hides the
  /// donation link. The GitHub downloads show it.
  static const playStoreBuild = String.fromEnvironment('CAP_STORE') == 'play';

  static bool get canDonate => buyMeACoffee.isNotEmpty && !playStoreBuild;
  static String get feedback => googleForm.isNotEmpty ? googleForm : githubFeedback;
}

Future<void> _open(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

/// Counts launches and, once Cap has been used for a few days, asks once
/// for feedback and support. "Not now" asks again much later; "Don't ask
/// again" never asks again.
bool _countedThisRun = false;

Future<void> maybeAskForFeedback(BuildContext context) async {
  if (_countedThisRun) return; // the home page can open many times per run
  _countedThisRun = true;
  final s = Cap.settings;
  final now = DateTime.now().millisecondsSinceEpoch;
  final first = int.tryParse(s.get('support.firstRun')) ?? 0;
  if (first == 0) s.set('support.firstRun', '$now');
  final launches = (int.tryParse(s.get('support.launches')) ?? 0) + 1;
  s.set('support.launches', '$launches');
  if (s.flag('support.never')) return;
  final askAt = int.tryParse(s.get('support.askAtLaunch')) ?? 4;
  final days = first == 0 ? 0 : (now - first) / Duration.millisecondsPerDay;
  if (launches < askAt || days < 2) return;
  s.set('support.askAtLaunch', '${launches + 15}'); // asked; next time much later
  await Future<void>.delayed(const Duration(seconds: 3));
  if (!context.mounted || Cap.engine.hasMedia) return;
  await showDialog<void>(context: context, builder: (_) => const _AskDialog());
}

class _AskDialog extends StatelessWidget {
  const _AskDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.favorite_outline),
      title: const Text('Enjoying Cap?'),
      content: const Text(
          'Cap is free and made by one developer. A minute of feedback helps make it better.'),
      actions: [
        TextButton(
          onPressed: () {
            Cap.settings.setFlag('support.never', true);
            Navigator.pop(context);
          },
          child: const Text("Don't ask again"),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Not now')),
        if (CapLinks.canDonate)
          OutlinedButton(
            onPressed: () {
              Navigator.pop(context);
              showSupportSheet(context);
            },
            child: const Text('Support'),
          ),
        FilledButton(
          onPressed: () {
            Navigator.pop(context);
            showFeedbackSheet(context);
          },
          child: const Text('Give feedback'),
        ),
      ],
    );
  }
}

/// Feedback choices: the form (no account needed when a Google Form is set)
/// and GitHub for bug reports and ideas.
Future<void> showFeedbackSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(title: Text('Send feedback', style: TextStyle(fontWeight: FontWeight.w600))),
          if (CapLinks.googleForm.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.rate_review_outlined),
              title: const Text('Quick feedback form'),
              subtitle: const Text('No account needed · about a minute'),
              onTap: () => _open(CapLinks.googleForm),
            ),
          ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('Report a problem or suggest a feature'),
            subtitle: const Text('On GitHub'),
            onTap: () => _open(CapLinks.githubFeedback),
          ),
          ListTile(
            leading: const Icon(Icons.forum_outlined),
            title: const Text('Ask a question or chat with other users'),
            subtitle: const Text('GitHub Discussions'),
            onTap: () => _open(CapLinks.discussions),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );

/// "Pay what you want": stay free, or chip in on Buy Me a Coffee.
Future<void> showSupportSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Support the developer',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            const Text('Cap is free, with no ads and no tracking, and it stays that way. '
                'If it is useful to you, you can pay what you want. It is completely optional.'),
            const SizedBox(height: 16),
            if (CapLinks.canDonate)
              FilledButton.icon(
                icon: const Icon(Icons.coffee_outlined),
                label: const Text('Pay what you want (Buy Me a Coffee)'),
                onPressed: () {
                  Navigator.pop(c);
                  _open(CapLinks.buyMeACoffee);
                },
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.star_outline),
              label: const Text('Stay free: star Cap on GitHub'),
              onPressed: () {
                Navigator.pop(c);
                _open(CapLinks.repo);
              },
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(c);
                ScaffoldMessenger.maybeOf(context)
                    ?.showSnackBar(const SnackBar(content: Text('Thank you for using Cap! 💚')));
              },
              child: const Text('Keep using it free'),
            ),
          ]),
        ),
      ),
    );
