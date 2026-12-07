import 'package:path/path.dart' as p;

/// Human-readable name for a media path or URL.
///
/// Local paths are used as-is: a file may legitimately contain "%"
/// (e.g. "100% Love.mkv"), which is not URL encoding. Only real URLs are
/// percent-decoded, and a malformed one never throws.
String displayName(String uri, {bool withExtension = true}) {
  var s = uri;
  final isUrl = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]+://').hasMatch(uri);
  if (isUrl) {
    try {
      s = Uri.decodeFull(uri);
    } catch (_) {}
    s = s.split('?').first;
  }
  s = s.replaceAll(RegExp(r'[\/]+$'), '');
  final name = withExtension ? p.basename(s) : p.basenameWithoutExtension(s);
  return name.isEmpty ? uri : name;
}
