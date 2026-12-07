import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'settings.dart';

/// Per-headphone output settings.
class AudioOutput {
  AudioOutput({required this.device, this.volume = 100, this.latencyMs = 0});

  AudioDevice device;

  /// 0..200 (%). Each partner controls their own volume.
  double volume;

  /// Latency compensation in ms. Bluetooth headphones play audio late
  /// (typically 100-300 ms); a positive value plays this output's audio earlier
  /// so both headphones and the picture line up.
  int latencyMs;
}

/// One extra headphone in group mode: its own audio-only libmpv instance.
class GroupOutput {
  GroupOutput(this.player, this.output);

  final Player player;
  final AudioOutput output;
  final List<StreamSubscription> subs = [];

  /// Last measured offset from the picture clock (ms, +: ahead).
  final ValueNotifier<int> drift = ValueNotifier(0);
  int cooldown = 0;

  /// When this output last reported a position. A headphone whose audio
  /// device is still connecting stops reporting; the sync loop leaves it alone
  /// until it recovers instead of blocking on it.
  DateTime lastAlive = DateTime.now();
  bool get stalled => DateTime.now().difference(lastAlive) > const Duration(seconds: 2);

  Future<void> dispose() async {
    for (final s in subs) {
      await s.cancel();
    }
    subs.clear();
    await player.dispose();
    drift.dispose();
  }
}

/// Windows lists each Bluetooth headset twice: "Headphones (X)" (stereo,
/// A2DP) and "Headset (X Hands-Free)" (mono call profile). Opening the call
/// profile switches the headset into call mode, which sounds bad, can stall for
/// seconds and cuts the stereo stream, so group mode avoids it.
bool isCallProfile(AudioDevice d) {
  final s = d.description.toLowerCase();
  return s.contains('hands-free') || s.contains('hands free') || s.contains('handsfree');
}

/// Identifies the physical headset behind an output, so the same headset is
/// not added twice through its two Windows profiles.
String physicalKey(AudioDevice d) {
  var s = d.description.isEmpty ? d.name : d.description;
  final m = RegExp(r'^[^(]*\((.*)\)\s*$').firstMatch(s);
  if (m != null) s = m.group(1)!;
  s = s.replaceAll(RegExp(r'\s*hands[- ]?free', caseSensitive: false), '');
  return s.trim().toLowerCase();
}

enum LoopMode { off, one, all }

/// The playback engine.
///
/// [main] renders the video and the first headphone's audio. In couple/group
/// mode each extra headphone gets its own audio-only libmpv instance
/// ([extras], up to 7) playing the same media. A sync loop keeps every one
/// locked to the main clock (smooth rate correction for small drift, re-seek
/// for big drift).
///
/// Desktop (Windows) only: mobile OSes route media audio to one Bluetooth
/// device; there, couple mode is provided by OS audio sharing instead.
class CapEngine extends ChangeNotifier {
  CapEngine(this.settings) {
    main = Player(
      configuration: const PlayerConfiguration(title: 'Cap'),
    );
    video = VideoController(main);
    final log = Platform.environment['CAP_MPV_LOG'];
    if (log != null) _native(main).setProperty('log-file', '$log.1.txt');
    _native(main).setProperty('volume-max', '200');
    _native(main).setProperty('screenshot-format', 'png');
    _native(main).setProperty('secondary-sid', 'no'); // one subtitle at a time
    _subs.add(main.stream.playing.listen((_) => notifyListeners()));
    _subs.add(main.stream.completed.listen(_onCompleted));
    _subs.add(main.stream.playlist.listen(_onPlaylist));
    _subs.add(main.stream.audioDevices.listen((d) {
      devices = d;
      notifyListeners();
    }));
    _subs.add(main.stream.tracks.listen((_) => notifyListeners()));
    _subs.add(main.stream.error.listen((e) => osd('Error: $e')));
    _resumeTimer =
        Timer.periodic(const Duration(seconds: 5), (_) => _saveResume());
  }

  final CapSettings settings;
  late final Player main;
  late final VideoController video;

  /// Extra headphones in group mode (empty = single headphone).
  final List<GroupOutput> extras = [];

  /// First extra headphone (the classic "couple mode" partner).
  Player? get partner => extras.isEmpty ? null : extras.first.player;
  AudioOutput? get partnerOutput => extras.isEmpty ? null : extras.first.output;
  Iterable<AudioOutput> get allOutputs => [mainOutput, ...extras.map((g) => g.output)];
  int get listenerCount => 1 + extras.length;
  static const maxListeners = maxExtraOutputs + 1;
  late AudioOutput mainOutput = AudioOutput(device: AudioDevice.auto());

  List<AudioDevice> devices = const [];
  List<Media> queue = [];
  int queueIndex = 0;
  String? get currentUri =>
      queue.isEmpty ? null : queue[queueIndex.clamp(0, queue.length - 1)].uri;

  double rate = 1.0;
  bool muted = false;
  LoopMode loop = LoopMode.off;
  int subtitleDelayMs = 0;
  int audioDelayMs = 0; // user A/V sync tweak (J/K), applied to both outputs
  Duration? abA, abB; // A-B repeat points
  DateTime? sleepAt;
  bool nightMode = false;
  bool dialogueBoost = false;

  /// Last on-screen message (VLC-style OSD). UI listens via [osdNotifier].
  final ValueNotifier<String?> osdNotifier = ValueNotifier(null);
  Timer? _osdTimer, _syncTimer, _resumeTimer, _sleepTimer, _abTimer;
  final List<StreamSubscription> _subs = [];

  /// Largest current drift across the extra headphones (ms). Shown in the UI.
  final ValueNotifier<int> driftMs = ValueNotifier(0);

  bool get hasMedia => queue.isNotEmpty;
  bool get coupleMode => extras.isNotEmpty;
  static bool get supportsCoupleModeInApp =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  static NativePlayer _native(Player p) => p.platform as NativePlayer;

  void osd(String message) {
    osdNotifier.value = message;
    _osdTimer?.cancel();
    _osdTimer = Timer(const Duration(milliseconds: 1600),
        () => osdNotifier.value = null);
  }

  // ------------------------------------------------------------------ open
  /// True while the current queue is private (incognito stream, or the
  /// global Incognito setting): nothing about it is saved.
  bool privateSession = false;
  bool get _remember => !privateSession && !settings.incognito;

  Future<void> openAll(List<String> uris, {int index = 0, bool incognito = false, bool play = true}) async {
    if (uris.isEmpty) return;
    _saveResume();
    privateSession = incognito;
    queue = uris.map((u) {
      final resume =
          (_remember && settings.resumePlayback) ? settings.resumePositionFor(u) : null;
      return Media(u, start: (resume != null && resume.inSeconds > 10) ? resume : null);
    }).toList();
    queueIndex = index;
    abA = abB = null;
    if (_remember) {
      // Only the file actually started goes to Recent (not a whole folder).
      settings.addRecent(uris[index]);
      settings.saveSession(uris, index);
    }
    await main.open(Playlist(queue, index: index), play: play);
    await _applyLoop();
    if (coupleMode) await _reopenPartners();
    final resume = queue[index].start;
    if (resume != null) osd('Resumed at ${fmtDuration(resume)}');
    notifyListeners();
  }

  /// App start: reopen what was playing when Cap was closed, paused at the
  /// same spot (local files that still exist, and saved web addresses).
  Future<bool> restoreLastSession() async {
    if (!settings.reopenLast || settings.incognito) return false;
    final uris = settings.lastSession;
    if (uris.isEmpty) return false;
    var index = settings.lastSessionIndex.clamp(0, uris.length - 1);
    final current = uris[index];
    final keep = uris.where((u) => u.contains('://') || File(u).existsSync()).toList();
    if (!keep.contains(current)) return false;
    index = keep.indexOf(current);
    await openAll(keep, index: index, play: false);
    return true;
  }

  Future<void> open(String uri) => openAll([uri]);

  void _onPlaylist(Playlist p) {
    if (p.index != queueIndex) {
      _saveResume();
      queueIndex = p.index;
      if (_remember && p.index >= 0 && p.index < queue.length) {
        settings.addRecent(queue[p.index].uri);
        settings.saveSession(queue.map((m) => m.uri).toList(), p.index);
      }
      for (final g in extras) {
        g.player.jump(p.index);
      }
      abA = abB = null;
      notifyListeners();
    }
  }

  void _onCompleted(bool done) {
    if (!done) return;
    final uri = currentUri;
    if (uri != null && _remember) settings.saveResumePosition(uri, null);
    // Finished the last item: nothing to reopen next time.
    if (_remember && queueIndex >= queue.length - 1) settings.saveSession(const [], 0);
  }

  void _saveResume() {
    final uri = currentUri;
    if (uri == null || !settings.resumePlayback || !_remember) return;
    final pos = main.state.position, dur = main.state.duration;
    if (dur.inSeconds < 60) return;
    if (pos.inSeconds < 10 || dur - pos < const Duration(seconds: 20)) {
      settings.saveResumePosition(uri, null);
    } else {
      settings.saveResumePosition(uri, pos);
    }
  }

  // ------------------------------------------------------------ transport
  Future<void> playOrPause() async {
    await main.playOrPause();
    // Partner follows in the sync loop, but react immediately too.
    for (final g in extras) {
      main.state.playing ? await g.player.play() : await g.player.pause();
    }
    osd(main.state.playing ? 'Play' : 'Pause');
  }

  Future<void> stop() async {
    _saveResume();
    await main.stop();
    for (final g in extras) {
      await g.player.stop();
    }
    queue = [];
    privateSession = false;
    settings.saveSession(const [], 0); // stopped on purpose: don't reopen
    notifyListeners();
  }

  /// Exact playback position from mpv (finer than the position stream),
  /// used to keep Wi-Fi listeners in sync.
  Future<Duration> precisePosition() async {
    try {
      final v = double.tryParse(await _native(main).getProperty('time-pos'));
      if (v != null) return Duration(microseconds: (v * 1e6).round());
    } catch (_) {}
    return main.state.position;
  }

  /// Saves the position now (the app is going to the background or closing).
  void saveNow() => _saveResume();

  Future<void> seek(Duration to) async {
    final dur = main.state.duration;
    if (to < Duration.zero) to = Duration.zero;
    if (dur > Duration.zero && to > dur) to = dur;
    await main.seek(to);
    for (final g in extras) {
      g.cooldown = 4;
      await g.player.seek(to);
    }
  }

  Future<void> seekRelative(Duration delta) async {
    await seek(main.state.position + delta);
    final s = delta.inSeconds;
    osd('${s >= 0 ? '+' : ''}${s}s  ${fmtDuration(main.state.position + delta)}');
  }

  Future<void> seekPercent(double fraction) async {
    final d = main.state.duration;
    if (d == Duration.zero) return;
    await seek(d * fraction);
    osd('${(fraction * 100).round()}%');
  }

  Future<void> next() => main.next();
  Future<void> previous() => main.previous();

  // -------------------------------------------------------------- playlist
  Future<void> addToQueue(List<String> uris) async {
    if (!hasMedia) return openAll(uris);
    for (final u in uris) {
      final m = Media(u);
      queue.add(m);
      await main.add(m);
      for (final g in extras) {
        await g.player.add(Media(u));
      }
    }
    osd('Added ${uris.length} to playlist');
    notifyListeners();
  }

  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= queue.length || index == queueIndex) return;
    queue.removeAt(index);
    await main.remove(index);
    for (final g in extras) {
      await g.player.remove(index);
    }
    if (index < queueIndex) queueIndex--;
    notifyListeners();
  }

  Future<void> jumpTo(int index) async {
    if (index < 0 || index >= queue.length) return;
    await main.jump(index);
  }

  // -------------------------------------------------------------- chapters
  Future<List<({String title, Duration time})>> chapters() async {
    final n = _native(main);
    final count = int.tryParse(await n.getProperty('chapters')) ?? 0;
    return [
      for (var i = 0; i < count; i++)
        (
          title: await n.getProperty('chapter-list/$i/title').then((t) => t.isEmpty ? 'Chapter ${i + 1}' : t),
          time: Duration(milliseconds: ((double.tryParse(await n.getProperty('chapter-list/$i/time')) ?? 0) * 1000).round()),
        )
    ];
  }

  Future<void> seekChapter(int delta) async {
    final n = _native(main);
    final current = int.tryParse(await n.getProperty('chapter')) ?? 0;
    await n.setProperty('chapter', '${current + delta}');
    for (final g in extras) {
      g.cooldown = 0; // let the sync loop re-seek immediately
    }
    osd('Chapter ${current + delta + 1}');
  }

  // ------------------------------------------------------------ media info
  Future<Map<String, String>> mediaInfo() async {
    final n = _native(main);
    Future<String> g(String prop) async {
      try {
        return await n.getProperty(prop);
      } catch (_) {
        return '';
      }
    }

    final size = int.tryParse(await g('file-size')) ?? 0;
    final info = <String, String>{
      'File': await g('filename'),
      'Title': await g('media-title'),
      'Container': await g('file-format'),
      'Size': size > 0 ? '${(size / 1048576).toStringAsFixed(1)} MB' : '',
      'Duration': fmtDuration(main.state.duration),
      'Video codec': await g('video-format'),
      'Resolution': '${await g('width')} × ${await g('height')}',
      'Frame rate': await g('container-fps'),
      'Video bitrate': _kbps(await g('video-bitrate')),
      'Hardware decoding': await g('hwdec-current'),
      'Pixel format': await g('video-params/pixelformat'),
      'Audio codec': await g('audio-codec-name'),
      'Channels': await g('audio-params/channel-count'),
      'Sample rate': await g('audio-params/samplerate'),
      'Audio bitrate': _kbps(await g('audio-bitrate')),
      'Audio tracks': '${main.state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').length}',
      'Subtitle tracks': '${main.state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').length}',
    };
    info.removeWhere((k, v) => v.trim().isEmpty || v.trim() == '×');
    return info;
  }

  static String _kbps(String bps) {
    final v = double.tryParse(bps);
    return v == null || v <= 0 ? '' : '${(v / 1000).round()} kb/s';
  }

  Future<void> frameStep() async {
    await _native(main).command(['frame-step']);
    osd('Next frame');
  }

  Future<void> frameBackStep() async {
    await _native(main).command(['frame-back-step']);
    osd('Previous frame');
  }

  Future<void> setRate(double r) async {
    rate = double.parse(r.clamp(0.25, 4.0).toStringAsFixed(2));
    await main.setRate(rate);
    for (final g in extras) {
      await g.player.setRate(rate);
    }
    osd('Speed ${rate.toStringAsFixed(2)}x');
    notifyListeners();
  }

  // ---------------------------------------------------------------- volume
  Future<void> setMainVolume(double v) async {
    mainOutput.volume = v.clamp(0, settings.maxVolume);
    muted = false;
    await main.setVolume(mainOutput.volume);
    osd('Volume ${mainOutput.volume.round()}%');
    notifyListeners();
  }

  Future<void> setPartnerVolume(double v) async {
    if (extras.isEmpty) return;
    await setHeadphoneVolume(extras.first, v);
  }

  /// Shortcut volume changes adjust every headphone together.
  Future<void> nudgeVolume(double delta) async {
    await setMainVolume(mainOutput.volume + delta);
    if (extras.isEmpty) return;
    for (final g in extras) {
      await setHeadphoneVolume(g, g.output.volume + delta);
    }
    osd('Volume ${allOutputs.map((o) => '${o.volume.round()}%').join(' / ')}');
  }

  Future<void> toggleMute() async {
    muted = !muted;
    await main.setVolume(muted ? 0 : mainOutput.volume);
    for (final g in extras) {
      await g.player.setVolume(muted ? 0 : g.output.volume);
    }
    osd(muted ? 'Muted' : 'Unmuted');
    notifyListeners();
  }

  // ----------------------------------------------------------- audio sync
  Future<void> setMainDevice(AudioDevice d) async {
    mainOutput.device = d;
    await main.setAudioDevice(d);
    notifyListeners();
  }

  Future<void> setMainLatency(int ms) async {
    mainOutput.latencyMs = ms;
    settings.setLatencyFor(mainOutput.device.name, ms);
    await _applyAudioDelay();
    notifyListeners();
  }

  Future<void> setPartnerLatency(int ms) async {
    if (extras.isNotEmpty) await setHeadphoneLatency(extras.first, ms);
  }

  Future<void> nudgeAudioDelay(int deltaMs) async {
    audioDelayMs += deltaMs;
    await _applyAudioDelay();
    osd('Audio delay $audioDelayMs ms');
    notifyListeners();
  }

  Future<void> _applyAudioDelay() async {
    String sec(int ms) => (ms / 1000).toStringAsFixed(3);
    await _native(main)
        .setProperty('audio-delay', sec(audioDelayMs - mainOutput.latencyMs));
    for (final g in extras) {
      await _native(g.player)
          .setProperty('audio-delay', sec(audioDelayMs - g.output.latencyMs));
    }
  }

  // ------------------------------------------------- group (multi-headphone) mode
  /// Highest number of extra headphones. Together with [main] that makes 8
  /// listeners. A single Bluetooth radio usually handles 2-3 streams well;
  /// more needs extra USB Bluetooth dongles or wired/USB headphones.
  static const maxExtraOutputs = 7;

  /// Adds one more headphone that plays the same film, kept in sync with the
  /// picture. The first call switches group mode on.
  Future<GroupOutput?> addHeadphone(AudioDevice device,
      {double? volume, int? latencyMs}) async {
    if (extras.length >= maxExtraOutputs) {
      osd('Group is full ($maxListeners headphones)');
      return null;
    }
    final key = physicalKey(device);
    final inUse = [if (mainOutput.device.name != 'auto') mainOutput.device, ...extras.map((x) => x.output.device)];
    if (inUse.any((d) => d.name == device.name || physicalKey(d) == key)) {
      osd('That headphone is already in the group');
      return null;
    }
    final out = AudioOutput(
      device: device,
      volume: volume ?? mainOutput.volume,
      latencyMs: latencyMs ?? settings.latencyFor(device.name),
    );
    final p = Player(
        configuration: PlayerConfiguration(title: 'Cap headphone ${extras.length + 2}'));
    final g = GroupOutput(p, out);
    final n = _native(p);
    final log = Platform.environment['CAP_MPV_LOG'];
    if (log != null) await n.setProperty('log-file', '$log.${extras.length + 2}.txt');
    await n.setProperty('vid', 'no'); // audio only - no extra video decode
    await n.setProperty('sid', 'no');
    await n.setProperty('volume-max', '200');
    await p.setAudioDevice(device);
    await p.setVolume(muted ? 0 : out.volume);
    extras.add(g);
    g.subs.add(p.stream.tracks.listen((_) => _mirrorAudioTrack(g)));
    g.subs.add(p.stream.position.listen((_) => g.lastAlive = DateTime.now()));
    if (hasMedia) await _reopenExtra(g);
    await _applyAudioFilters();
    await _applyLoop();
    _syncTimer ??=
        Timer.periodic(const Duration(milliseconds: 250), (_) => _syncTick());
    _rememberGroup();
    osd(extras.length == 1 ? 'Couple mode ON' : 'Group: $listenerCount headphones');
    notifyListeners();
    return g;
  }

  Future<void> removeHeadphone(GroupOutput g) async {
    if (!extras.remove(g)) return;
    await g.dispose();
    _rememberGroup();
    if (extras.isEmpty) {
      _syncTimer?.cancel();
      _syncTimer = null;
      driftMs.value = 0;
      osd('Group mode OFF');
    } else {
      osd('Group: $listenerCount headphones');
    }
    notifyListeners();
  }

  /// Back to a single headphone.
  Future<void> stopGroup() async {
    _syncTimer?.cancel();
    _syncTimer = null;
    final all = List.of(extras);
    extras.clear();
    for (final g in all) {
      await g.dispose();
    }
    driftMs.value = 0;
    if (all.isNotEmpty) osd('Group mode OFF');
    notifyListeners();
  }

  Future<void> setHeadphoneDevice(GroupOutput g, AudioDevice d) async {
    g.output.device = d;
    await g.player.setAudioDevice(d);
    _rememberGroup();
    await setHeadphoneLatency(g, settings.latencyFor(d.name, g.output.latencyMs));
  }

  Future<void> setHeadphoneVolume(GroupOutput g, double v) async {
    g.output.volume = v.clamp(0, settings.maxVolume);
    await g.player.setVolume(muted ? 0 : g.output.volume);
    notifyListeners();
  }

  Future<void> setHeadphoneLatency(GroupOutput g, int ms) async {
    g.output.latencyMs = ms;
    settings.setLatencyFor(g.output.device.name, ms);
    await _applyAudioDelay();
    notifyListeners();
  }

  void _rememberGroup() {
    if (extras.isEmpty) return; // keep the last group for "Restore"
    settings.lastGroup = [for (final g in extras) g.output.device.name];
  }

  /// Re-adds the headphones of the last group that are connected right now.
  Future<int> restoreLastGroup() async {
    var added = 0;
    for (final name in settings.lastGroup) {
      final d = devices.where((x) => x.name == name);
      if (d.isEmpty) continue;
      if (await addHeadphone(d.first) != null) added++;
    }
    return added;
  }

  // Back-compat helpers for the original two-headphone API.
  Future<void> enableCoupleMode(AudioDevice device,
          {double volume = 100, int latencyMs = 0}) async =>
      addHeadphone(device, volume: volume, latencyMs: latencyMs);
  Future<void> disableCoupleMode() => stopGroup();

  Future<void> _reopenPartners() async {
    for (final g in extras) {
      await _reopenExtra(g);
    }
  }

  Future<void> _reopenExtra(GroupOutput g) async {
    if (queue.isEmpty) return;
    final at = main.state.position;
    final medias = [
      for (var i = 0; i < queue.length; i++)
        Media(queue[i].uri, start: i == queueIndex ? at : null)
    ];
    await g.player.open(Playlist(medias, index: queueIndex), play: main.state.playing);
    await g.player.setRate(rate);
    await _applyAudioDelay();
    g.cooldown = 6;
  }

  /// Every headphone must play the same audio track (language) as the main one.
  Future<void> _mirrorAudioTrack(GroupOutput g) async {
    final p = g.player;
    final want = main.state.track.audio.id;
    if (p.state.track.audio.id == want) return;
    final match = p.state.tracks.audio.where((t) => t.id == want);
    if (match.isNotEmpty) await p.setAudioTrack(match.first);
  }

  void _syncTick() {
    if (queue.isEmpty || extras.isEmpty) return;
    var worst = 0;
    for (final g in List.of(extras)) {
      final d = _syncOne(g);
      if (d.abs() > worst.abs()) worst = d;
    }
    driftMs.value = worst;
  }

  /// Keeps [g] locked to the picture; returns its drift in ms (+: ahead).
  int _syncOne(GroupOutput g) {
    final p = g.player;
    // Paused outputs don't report positions; only judge staleness while playing.
    if (!p.state.playing) g.lastAlive = DateTime.now();
    if (main.state.playing && p.state.playing && g.stalled) return g.drift.value;
    if (main.state.playing != p.state.playing) {
      main.state.playing ? p.play() : p.pause();
    }
    if (!main.state.playing || main.state.buffering || p.state.buffering) {
      return g.drift.value;
    }
    if (g.cooldown > 0) {
      g.cooldown--;
      return g.drift.value;
    }
    final drift = (p.state.position - main.state.position).inMilliseconds;
    g.drift.value = drift;
    if (drift.abs() > 350) {
      // Hard resync. Aim slightly ahead to absorb the seek time.
      p.seek(main.state.position + const Duration(milliseconds: 60));
      g.cooldown = 4;
    } else if (drift.abs() > 25) {
      // Soft correction: tiny speed change, inaudible thanks to mpv's
      // pitch-preserving scaletempo filter. Converges in a few seconds.
      final correction = (-drift / 4000).clamp(-0.05, 0.05);
      p.setRate(rate * (1 + correction));
    } else if (p.state.rate != rate) {
      p.setRate(rate);
    }
    return drift;
  }

  // ------------------------------------------------------------ tracks
  Future<void> cycleAudioTrack() async {
    final tracks = main.state.tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    if (tracks.isEmpty) return osd('No audio tracks');
    final i = tracks.indexWhere((t) => t.id == main.state.track.audio.id);
    final next = tracks[(i + 1) % tracks.length];
    await setAudioTrack(next);
  }

  Future<void> setAudioTrack(AudioTrack t) async {
    await main.setAudioTrack(t);
    for (final g in extras) {
      final p = g.player;
      if (t.uri) {
        await p.setAudioTrack(AudioTrack.uri(t.id, title: t.title));
      } else {
        final m = p.state.tracks.audio.where((x) => x.id == t.id);
        if (m.isNotEmpty) await p.setAudioTrack(m.first);
      }
    }
    osd('Audio: ${trackLabel(t.title, t.language, t.id)}');
  }

  Future<void> cycleSubtitleTrack() async {
    final tracks = main.state.tracks.subtitle
        .where((t) => t.id != 'auto')
        .toList();
    if (tracks.isEmpty) return osd('No subtitles');
    final i = tracks.indexWhere((t) => t.id == main.state.track.subtitle.id);
    final next = tracks[(i + 1) % tracks.length];
    await main.setSubtitleTrack(next);
    osd('Subtitle: ${next.id == 'no' ? 'Off' : trackLabel(next.title, next.language, next.id)}');
  }

  Future<void> loadExternalSubtitle(String uri, {String? title}) async {
    await main.setSubtitleTrack(SubtitleTrack.uri(uri, title: title));
    osd('Subtitle loaded');
  }

  Future<void> nudgeSubtitleDelay(int deltaMs) async {
    subtitleDelayMs += deltaMs;
    await _native(main)
        .setProperty('sub-delay', (subtitleDelayMs / 1000).toStringAsFixed(3));
    osd('Subtitle delay $subtitleDelayMs ms');
    notifyListeners();
  }

  // ----------------------------------------------------------- video
  static const aspectRatios = ['no', '16:9', '4:3', '21:9', '2.35:1', '1:1', '5:4', '16:10'];
  int _aspect = 0;
  Future<void> cycleAspectRatio() =>
      setAspectRatio(aspectRatios[(_aspect + 1) % aspectRatios.length]);

  Future<void> setAspectRatio(String a) async {
    _aspect = aspectRatios.indexOf(a).clamp(0, aspectRatios.length - 1);
    await _native(main).setProperty('video-aspect-override', a == 'no' ? '-1' : a);
    osd('Aspect ratio: ${a == 'no' ? 'Default' : a}');
  }

  static const zooms = [0.0, 0.25, 0.5, -0.25];
  int _zoom = 0;
  Future<void> cycleZoom() async {
    _zoom = (_zoom + 1) % zooms.length;
    await _native(main).setProperty('video-zoom', zooms[_zoom].toString());
    osd('Zoom: ${['1x', '1.25x', '1.5x', '0.75x'][_zoom]}');
  }

  int _rotation = 0;
  Future<void> rotate() async {
    _rotation = (_rotation + 90) % 360;
    await _native(main).setProperty('video-rotate', '$_rotation');
    osd('Rotate $_rotation°');
  }

  bool deinterlace = false;
  Future<void> toggleDeinterlace() async {
    deinterlace = !deinterlace;
    await _native(main).setProperty('deinterlace', deinterlace ? 'yes' : 'no');
    osd('Deinterlace ${deinterlace ? 'on' : 'off'}');
  }

  /// Video equalizer: brightness / contrast / saturation / gamma (-100..100).
  final Map<String, int> videoEq = {
    'brightness': 0, 'contrast': 0, 'saturation': 0, 'gamma': 0
  };
  Future<void> setVideoEq(String key, int value) async {
    videoEq[key] = value.clamp(-100, 100);
    await _native(main).setProperty(key, '${videoEq[key]}');
    notifyListeners();
  }

  Future<Uint8List?> screenshot() => main.screenshot(format: 'image/png');

  // ------------------------------------------------------------- audio fx
  Future<void> toggleNightMode() async {
    nightMode = !nightMode;
    await _applyAudioFilters();
    osd('Night mode ${nightMode ? 'on (quiet explosions, clear voices)' : 'off'}');
    notifyListeners();
  }

  Future<void> toggleDialogueBoost() async {
    dialogueBoost = !dialogueBoost;
    await _applyAudioFilters();
    osd('Dialogue boost ${dialogueBoost ? 'on' : 'off'}');
    notifyListeners();
  }

  /// 10-band graphic equalizer gains in dB, VLC-style bands.
  static const eqBands = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
  final List<double> eqGains = List.filled(10, 0);
  Future<void> setEqGain(int band, double db) async {
    eqGains[band] = db.clamp(-12, 12);
    await _applyAudioFilters();
    notifyListeners();
  }

  Future<void> _applyAudioFilters() async {
    final f = <String>[];
    if (nightMode) f.add('lavfi=[dynaudnorm=f=200:g=15:m=8]');
    if (dialogueBoost) {
      f.add('lavfi=[equalizer=f=2500:t=q:w=1.2:g=6,equalizer=f=150:t=q:w=1:g=-3]');
    }
    for (var i = 0; i < eqBands.length; i++) {
      if (eqGains[i] != 0) {
        f.add('lavfi=[equalizer=f=${eqBands[i]}:t=o:w=1:g=${eqGains[i].toStringAsFixed(1)}]');
      }
    }
    final value = f.join(',');
    await _native(main).setProperty('af', value);
    for (final g in extras) {
      await _native(g.player).setProperty('af', value);
    }
  }

  // -------------------------------------------------- loop / A-B / sleep
  Future<void> cycleLoop() async {
    loop = LoopMode.values[(loop.index + 1) % LoopMode.values.length];
    await _applyLoop();
    osd({LoopMode.off: 'Loop off', LoopMode.one: 'Repeat one', LoopMode.all: 'Repeat all'}[loop]!);
    notifyListeners();
  }

  Future<void> _applyLoop() async {
    final m = {LoopMode.off: PlaylistMode.none, LoopMode.one: PlaylistMode.single, LoopMode.all: PlaylistMode.loop}[loop]!;
    await main.setPlaylistMode(m);
    for (final g in extras) {
      await g.player.setPlaylistMode(m);
    }
  }

  /// First press sets A, second sets B, third clears.
  void abRepeat() {
    final pos = main.state.position;
    if (abA == null) {
      abA = pos;
      osd('A-B repeat: A = ${fmtDuration(pos)}');
    } else if (abB == null && pos > abA!) {
      abB = pos;
      osd('A-B repeat: ${fmtDuration(abA!)} → ${fmtDuration(pos)}');
      _abTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (abA != null && abB != null && main.state.position >= abB!) seek(abA!);
      });
    } else {
      abA = abB = null;
      _abTimer?.cancel();
      osd('A-B repeat off');
    }
    notifyListeners();
  }

  void setSleepTimer(Duration? after) {
    _sleepTimer?.cancel();
    if (after == null) {
      sleepAt = null;
      osd('Sleep timer off');
    } else {
      sleepAt = DateTime.now().add(after);
      _sleepTimer = Timer(after, () async {
        await main.pause();
        for (final g in extras) {
          await g.player.pause();
        }
        sleepAt = null;
        notifyListeners();
      });
      osd('Sleep in ${after.inMinutes} min');
    }
    notifyListeners();
  }

  @override
  Future<void> dispose() async {
    _saveResume();
    for (final t in [_osdTimer, _syncTimer, _resumeTimer, _sleepTimer, _abTimer]) {
      t?.cancel();
    }
    for (final s in _subs) {
      await s.cancel();
    }
    await disableCoupleMode();
    await main.dispose();
    super.dispose();
  }
}

String trackLabel(String? title, String? lang, String id) {
  final parts = [if (title != null && title.isNotEmpty) title, if (lang != null && lang.isNotEmpty) lang];
  return parts.isEmpty ? 'Track $id' : parts.join(' · ');
}

String fmtDuration(Duration d) {
  final neg = d.isNegative;
  d = d.abs();
  String two(int n) => n.toString().padLeft(2, '0');
  final s = d.inHours > 0
      ? '${d.inHours}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}'
      : '${two(d.inMinutes)}:${two(d.inSeconds % 60)}';
  return neg ? '-$s' : s;
}
