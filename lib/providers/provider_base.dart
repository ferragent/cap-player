import '../core/settings.dart';

/// One input a provider needs (API key, URL, model...). The settings screen
/// renders these automatically, so adding a provider needs no UI work.
class ProviderField {
  const ProviderField(this.key, this.label,
      {this.secret = false, this.hint, this.help, this.fallback = '', this.optional = false});

  final String key;
  final String label;
  final bool secret;
  final bool optional;
  final String? hint;
  final String? help;
  final String fallback;
}

/// Common description of any online service CAP can use.
abstract class ServiceProvider {
  String get id;
  String get name;

  /// Plain-language summary of what is free (shown as a badge).
  String get freeTier;

  /// Where to get a key (null = no key needed).
  String? get signupUrl => null;

  List<ProviderField> get fields => const [];

  /// ISO codes supported, or null for "all / depends on the service".
  Set<String>? get languageCodes => null;

  bool supports(String code) {
    final l = languageCodes;
    return l == null || l.contains(code) || l.contains(code.split('-').first);
  }

  /// Value of a field for this provider, falling back to its default.
  String value(CapSettings s, String field) {
    final f = fields.where((x) => x.key == field);
    return s.get('$id.$field', f.isEmpty ? '' : f.first.fallback);
  }

  bool isConfigured(CapSettings s) =>
      fields.where((f) => !f.optional).every((f) => value(s, f.key).isNotEmpty);
}

class ProviderException implements Exception {
  const ProviderException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Parses a user-entered service address and refuses unsafe ones: anything
/// that is not https, except plain http to this computer or the local
/// network (Ollama, a self-hosted LibreTranslate...). This keeps API keys
/// and subtitles from crossing the internet unencrypted.
Uri safeServiceUri(String url) {
  final u = Uri.tryParse(url.trim());
  if (u == null || u.host.isEmpty || !(u.scheme == 'https' || u.scheme == 'http')) {
    throw ProviderException('"$url" is not a valid web address.');
  }
  if (u.userInfo.isNotEmpty) {
    throw const ProviderException('Addresses with a user name or password in them are not allowed.');
  }
  if (u.scheme == 'http' && !isLocalHost(u.host)) {
    throw ProviderException('For your security Cap only talks to ${u.host} over https://. '
        'Plain http:// is allowed only for services on this computer or your home network.');
  }
  return u;
}

bool isLocalHost(String host) {
  final h = host.toLowerCase();
  if (h == 'localhost' || h == '::1' || h == '[::1]' || h.endsWith('.local')) return true;
  final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)\.(\d+)$').firstMatch(h);
  if (m == null) return false;
  final a = int.parse(m[1]!), b = int.parse(m[2]!);
  return a == 127 || a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31);
}

/// Azure-style region names only ("centralindia"): letters and digits.
String safeRegion(String region) {
  final r = region.trim().toLowerCase();
  if (!RegExp(r'^[a-z0-9]{2,40}$').hasMatch(r)) {
    throw ProviderException('"$region" is not a valid region name (example: centralindia).');
  }
  return r;
}
