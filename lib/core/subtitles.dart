/// Minimal SRT / WebVTT parsing and writing.
library;

class Cue {
  Cue(this.start, this.end, this.text);

  final Duration start;
  final Duration end;
  String text;

  bool contains(Duration t) => t >= start && t <= end;
}

final _timeRe = RegExp(
    r'(?:(\d+):)?(\d{1,2}):(\d{2})[,.](\d{1,3})\s*-->\s*(?:(\d+):)?(\d{1,2}):(\d{2})[,.](\d{1,3})');

Duration _dur(String? h, String m, String s, String ms) => Duration(
      hours: int.tryParse(h ?? '0') ?? 0,
      minutes: int.parse(m),
      seconds: int.parse(s),
      milliseconds: int.parse(ms.padRight(3, '0')),
    );

final _tagRe = RegExp(r'<[^>]+>|\{\\[^}]*\}');

/// Parses SRT or VTT text into cues, sorted by start time.
List<Cue> parseSubtitles(String content) {
  final text = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final blocks = text.split(RegExp(r'\n\s*\n'));
  final cues = <Cue>[];
  for (final block in blocks) {
    final lines = block.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final m = _timeRe.firstMatch(lines[i]);
      if (m == null) continue;
      final body = lines
          .sublist(i + 1)
          .map((l) => l.replaceAll(_tagRe, '').trim())
          .where((l) => l.isNotEmpty)
          .join('\n');
      if (body.isNotEmpty) {
        cues.add(Cue(
          _dur(m.group(1), m.group(2)!, m.group(3)!, m.group(4)!),
          _dur(m.group(5), m.group(6)!, m.group(7)!, m.group(8)!),
          body,
        ));
      }
      break;
    }
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}

String _fmt(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final ms = (d.inMilliseconds % 1000).toString().padLeft(3, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)},$ms';
}

/// Serialises cues as SRT.
String toSrt(List<Cue> cues) {
  final b = StringBuffer();
  for (var i = 0; i < cues.length; i++) {
    b
      ..writeln(i + 1)
      ..writeln('${_fmt(cues[i].start)} --> ${_fmt(cues[i].end)}')
      ..writeln(cues[i].text)
      ..writeln();
  }
  return b.toString();
}

/// Index of the cue showing at [t], or -1. Binary search over sorted cues.
int cueIndexAt(List<Cue> cues, Duration t) {
  var lo = 0, hi = cues.length - 1, found = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (cues[mid].start <= t) {
      found = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  // Walk back a little: overlapping cues are common.
  for (var i = found; i >= 0 && i > found - 4; i--) {
    if (cues[i].contains(t)) return i;
  }
  return -1;
}
