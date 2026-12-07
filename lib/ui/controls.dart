import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app.dart';
import '../core/cap_engine.dart';
import '../core/shortcuts.dart';
import '../core/names.dart';
import 'actions.dart';
import 'context_menu.dart';
import 'tracks_menu.dart';

bool get isMobile => Platform.isAndroid || Platform.isIOS;

/// CAP's own player overlay. Used both inline and in the fullscreen route.
class CapControls extends StatefulWidget {
  const CapControls({super.key, required this.state});

  final VideoState state;

  @override
  State<CapControls> createState() => _CapControlsState();
}

class _CapControlsState extends State<CapControls> {
  bool _visible = true;
  Timer? _hide;
  double? _dragVolume;
  final MenuController _menu = MenuController();
  Duration? _scrubbing;

  CapEngine get e => Cap.engine;

  @override
  void initState() {
    super.initState();
    _poke();
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _poke() {
    if (!_visible) setState(() => _visible = true);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && e.main.state.playing) setState(() => _visible = false);
    });
  }

  void _openMenu([Offset? at]) {
    _hide?.cancel();
    setState(() {}); // rebuild menu with fresh tracks/state
    final size = context.size ?? const Size(800, 450);
    _menu.open(position: at ?? Offset(size.width / 2 - 120, size.height / 3));
  }

  /// Builds the options menu; a bug in one entry must never take down the
  /// whole player (release builds would show a grey screen).
  List<Widget> _safeMenu() {
    try {
      return buildCapMenu(context, widget.state);
    } catch (err, st) {
      FlutterError.reportError(FlutterErrorDetails(exception: err, stack: st, library: 'cap menu'));
      return [
        MenuItemButton(onPressed: () => _act(CapAction.playPause), child: const Text('Play / Pause')),
        MenuItemButton(onPressed: () => _act(CapAction.openFile), child: const Text('Open file…')),
        MenuItemButton(onPressed: () => _act(CapAction.settings), child: const Text('Preferences')),
      ];
    }
  }

  Future<void> _act(CapAction a) async {
    _poke();
    await runAction(context, a, widget.state);
  }

  @override
  Widget build(BuildContext context) {
    return CapKeyHandler(
      video: widget.state,
      openMenu: _openMenu,
      child: Listener(
        onPointerSignal: (s) {
          if (s is PointerScrollEvent) e.nudgeVolume(s.scrollDelta.dy < 0 ? 5 : -5);
        },
        child: MouseRegion(
          onHover: (_) => _poke(),
          cursor: _visible ? SystemMouseCursors.basic : SystemMouseCursors.none,
          child: Stack(children: [
            Positioned.fill(
              child: MenuAnchor(
                controller: _menu,
                consumeOutsideTap: true,
                menuChildren: _safeMenu(),
                child: _gestureLayer(),
              ),
            ),
            _Caption(raised: _visible),
            const _Osd(),
            AnimatedOpacity(
              opacity: _visible ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: !_visible,
                child: Stack(children: [
                  Positioned(top: 0, left: 0, right: 0, child: _topBar()),
                  Positioned(bottom: 0, left: 0, right: 0, child: _bottomBar()),
                  if (isMobile) Center(child: _bigPlayButton()),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  // ----------------------------------------------------------- gestures
  Widget _gestureLayer() {
    return LayoutBuilder(builder: (context, c) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          if (_menu.isOpen) return _menu.close();
          if (isMobile) {
            setState(() => _visible = !_visible);
            if (_visible) _poke();
            return;
          }
          switch (Cap.settings.leftClickAction) {
            case 'menu':
              _openMenu(d.localPosition);
            case 'playpause':
              e.playOrPause();
              _poke();
            default:
              _poke();
          }
        },
        // Right click: VLC-style options menu. Long-press on touch screens.
        onSecondaryTapUp: (d) => _openMenu(d.localPosition),
        onLongPressStart: isMobile ? (d) => _openMenu(d.localPosition) : null,
        onDoubleTapDown: (d) {
          if (!isMobile) return;
          final left = d.localPosition.dx < c.maxWidth / 2;
          e.seekRelative(Duration(seconds: left ? -10 : 10));
        },
        onDoubleTap: isMobile ? () {} : () => widget.state.toggleFullscreen(),
        // Mobile: vertical swipe = volume (like MX Player), horizontal = seek.
        onVerticalDragStart: isMobile ? (_) => _dragVolume = e.mainOutput.volume : null,
        onVerticalDragUpdate: isMobile
            ? (d) {
                _dragVolume = ((_dragVolume ?? 100) - d.delta.dy / c.maxHeight * 150)
                    .clamp(0, Cap.settings.maxVolume);
                e.setMainVolume(_dragVolume!);
              }
            : null,
        onHorizontalDragUpdate: isMobile
            ? (d) {
                final base = _scrubbing ?? e.main.state.position;
                _scrubbing = base +
                    Duration(milliseconds: (d.delta.dx / c.maxWidth * 120000).round());
                e.osd('Seek ${fmtDuration(_scrubbing!)}');
              }
            : null,
        onHorizontalDragEnd: isMobile
            ? (_) {
                if (_scrubbing != null) e.seek(_scrubbing!);
                _scrubbing = null;
              }
            : null,
      );
    });
  }

  Widget _bigPlayButton() {
    return StreamBuilder<bool>(
      stream: e.main.stream.playing,
      initialData: e.main.state.playing,
      builder: (_, s) => IconButton.filledTonal(
        iconSize: 56,
        onPressed: () => _act(CapAction.playPause),
        icon: Icon(s.data! ? Icons.pause : Icons.play_arrow),
      ),
    );
  }

  // ------------------------------------------------------------ top bar
  Widget _topBar() {
    final uri = e.currentUri ?? '';
    final title = displayName(uri);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
            begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [Color(0xCC000000), Color(0x00000000)]),
      ),
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([e, Cap.translator]),
          builder: (context, _) => Row(children: [
            IconButton(
              tooltip: 'Close (S)',
              onPressed: () => _act(CapAction.stop),
              icon: const Icon(Icons.arrow_back),
            ),
            Expanded(
              child: Text(title,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            _chip(
              icon: Icons.headphones,
              label: e.extras.length > 1 ? 'Group ${e.listenerCount}' : (e.coupleMode ? 'Couple ON' : 'Couple'),
              active: e.coupleMode,
              tooltip: 'Couple / group headphones (D)',
              onTap: () => _act(CapAction.couplePanel),
            ),
            _chip(
              icon: Icons.translate,
              label: Cap.translator.enabled ? '${Cap.translator.target.native} ON' : Cap.translator.target.native,
              active: Cap.translator.enabled,
              tooltip: '${Cap.translator.target.name} translation (Y)',
              onTap: () => _act(CapAction.aiTranslate),
            ),
            IconButton(
              tooltip: 'Find subtitles online (Ctrl+U)',
              onPressed: () => _act(CapAction.onlineSubtitles),
              icon: const Icon(Icons.subtitles_outlined),
            ),
            TracksMenuButton(onOpen: _poke),
            IconButton(
              tooltip: 'Effects & equalizer (Ctrl+E)',
              onPressed: () => _act(CapAction.equalizer),
              icon: const Icon(Icons.equalizer),
            ),
            if (isMobile)
              ListenableBuilder(
                listenable: Cap.settings,
                builder: (_, _) => IconButton(
                  tooltip: orientationLabel(Cap.settings.orientation),
                  onPressed: () {
                    cycleOrientation();
                    _poke();
                  },
                  icon: Icon(orientationIcon(Cap.settings.orientation)),
                ),
              ),
            IconButton(
              tooltip: 'All options (right click)',
              onPressed: () {
                final size = context.size ?? const Size(800, 450);
                _openMenu(Offset(size.width - 300, 56));
              },
              icon: const Icon(Icons.menu),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _chip({required IconData icon, required String label, required bool active,
      required String tooltip, required VoidCallback onTap}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: tooltip,
        child: ActionChip(
          avatar: Icon(icon, size: 18, color: active ? Colors.black : scheme.primary),
          label: Text(label, style: TextStyle(color: active ? Colors.black : null)),
          backgroundColor: active ? scheme.primary : Colors.black45,
          side: BorderSide(color: scheme.primary.withValues(alpha: .6)),
          onPressed: onTap,
        ),
      ),
    );
  }

  // --------------------------------------------------------- bottom bar
  Widget _bottomBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 24, 12, 8),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
            begin: Alignment.bottomCenter, end: Alignment.topCenter,
            colors: [Color(0xDD000000), Color(0x00000000)]),
      ),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _seekBar(),
          ListenableBuilder(
            listenable: e,
            builder: (context, _) => Row(children: [
              IconButton(onPressed: () => _act(CapAction.previous), icon: const Icon(Icons.skip_previous), tooltip: 'Previous (P)'),
              StreamBuilder<bool>(
                stream: e.main.stream.playing,
                initialData: e.main.state.playing,
                builder: (_, s) => IconButton(
                  iconSize: 32,
                  tooltip: 'Play/Pause (Space)',
                  onPressed: () => _act(CapAction.playPause),
                  icon: Icon(s.data! ? Icons.pause_circle : Icons.play_circle),
                ),
              ),
              IconButton(onPressed: () => _act(CapAction.next), icon: const Icon(Icons.skip_next), tooltip: 'Next (N)'),
              if (!isMobile)
                IconButton(onPressed: () => _act(CapAction.stop), icon: const Icon(Icons.stop), tooltip: 'Stop (S)'),
              IconButton(
                tooltip: 'Loop (L)',
                onPressed: () => _act(CapAction.loop),
                icon: Icon(
                  e.loop == LoopMode.one ? Icons.repeat_one : Icons.repeat,
                  color: e.loop == LoopMode.off ? null : context.accent,
                ),
              ),
              if (e.abA != null)
                Text(e.abB == null ? 'A•' : 'A-B', style: TextStyle(color: context.accent)),
              _speedMenu(),
              const Spacer(),
              if (e.coupleMode)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Icon(Icons.headphones, color: context.accent2, size: 18),
                ),
              IconButton(
                tooltip: 'Mute (M)',
                onPressed: () => _act(CapAction.mute),
                icon: Icon(e.muted ? Icons.volume_off : Icons.volume_up),
              ),
              SizedBox(
                width: isMobile ? 100 : 140,
                child: Slider(
                  value: e.mainOutput.volume.clamp(0, Cap.settings.maxVolume),
                  max: Cap.settings.maxVolume,
                  label: '${e.mainOutput.volume.round()}%',
                  onChanged: (v) {
                    _poke();
                    e.setMainVolume(v);
                  },
                ),
              ),
              IconButton(
                tooltip: 'Fullscreen (F)',
                onPressed: () => _act(CapAction.fullscreen),
                icon: Icon(widget.state.isFullscreen() ? Icons.fullscreen_exit : Icons.fullscreen),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _speedMenu() {
    return PopupMenuButton<double>(
      tooltip: 'Speed ([ ])',
      onOpened: _poke,
      onSelected: e.setRate,
      itemBuilder: (_) => [
        for (final r in [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 3.0])
          CheckedPopupMenuItem(value: r, checked: e.rate == r, child: Text('${r}x')),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text('${e.rate.toStringAsFixed(e.rate == e.rate.roundToDouble() ? 0 : 2)}x',
            style: TextStyle(color: e.rate == 1 ? null : context.accent, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _seekBar() {
    return StreamBuilder<Duration>(
      stream: e.main.stream.position,
      initialData: e.main.state.position,
      builder: (context, snap) {
        final dur = e.main.state.duration;
        final pos = _scrubbing ?? snap.data ?? Duration.zero;
        final max = dur.inMilliseconds.toDouble();
        return Row(children: [
          Text(fmtDuration(pos), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
          Expanded(
            child: Slider(
              value: max <= 0 ? 0 : pos.inMilliseconds.clamp(0, max).toDouble(),
              max: max <= 0 ? 1 : max,
              secondaryTrackValue: max <= 0
                  ? null
                  : e.main.state.buffer.inMilliseconds.clamp(0, max).toDouble(),
              label: fmtDuration(pos),
              onChanged: (v) {
                _poke();
                setState(() => _scrubbing = Duration(milliseconds: v.round()));
              },
              onChangeEnd: (v) {
                e.seek(Duration(milliseconds: v.round()));
                setState(() => _scrubbing = null);
              },
            ),
          ),
          Text(fmtDuration(dur), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
        ]);
      },
    );
  }
}

/// VLC-style on-screen message in the top-left corner.
class _Osd extends StatelessWidget {
  const _Osd();

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 72,
      left: 24,
      right: 24,
      child: IgnorePointer(
        child: ValueListenableBuilder<String?>(
          valueListenable: Cap.engine.osdNotifier,
          builder: (_, msg, _) => AnimatedOpacity(
            opacity: msg == null ? 0 : 1,
            duration: const Duration(milliseconds: 150),
            child: Align(
              alignment: Alignment.topLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                child: Text(msg ?? '',
                    style: TextStyle(fontSize: 20, color: context.accent, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The one subtitle on screen. Cap draws subtitles itself (media_kit's own
/// subtitle view is switched off) so that exactly one is ever visible:
/// the live translation while it is on, otherwise the selected track.
class _Caption extends StatelessWidget {
  const _Caption({this.raised = false});

  /// Lift the subtitle above the control bar while the controls are shown.
  final bool raised;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final style = TextStyle(
      fontSize: (size.width / 34).clamp(16, 44),
      color: Colors.white,
      height: 1.3,
      fontFamilyFallback: const ['Nirmala UI', 'Noto Sans Malayalam', 'Kartika'],
      shadows: const [Shadow(blurRadius: 6), Shadow(blurRadius: 2)],
    );
    Widget box(String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .45), borderRadius: BorderRadius.circular(6)),
          child: Text(text, textAlign: TextAlign.center, style: style),
        );
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 200),
      left: 24,
      right: 24,
      bottom: raised ? 130 : (size.height * .06).clamp(24, 80),
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: Cap.translator,
          builder: (context, _) {
            final t = Cap.translator;
            if (t.enabled) {
              return Column(mainAxisSize: MainAxisSize.min, children: [
                ValueListenableBuilder<String?>(
                  valueListenable: t.current,
                  builder: (_, text, _) =>
                      text == null || text.isEmpty ? const SizedBox.shrink() : box(text),
                ),
                if (t.status.contains('error'))
                  Text(t.status, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
              ]);
            }
            // Only the primary track; a secondary subtitle is never shown.
            final player = Cap.engine.main;
            return StreamBuilder<List<String>>(
              stream: player.stream.subtitle,
              initialData: player.state.subtitle,
              builder: (_, snap) {
                final lines = snap.data ?? const [];
                final text = lines.isEmpty ? '' : lines.first.trim();
                return text.isEmpty ? const SizedBox.shrink() : box(text);
              },
            );
          },
        ),
      ),
    );
  }
}
