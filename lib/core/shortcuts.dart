import 'package:flutter/services.dart';

/// Every action that can be bound to a key.
enum CapAction {
  playPause, stop, fullscreen, exitFullscreen,
  seekBack3, seekFwd3, seekBack10, seekFwd10, seekBack60, seekFwd60,
  seekBack300, seekFwd300,
  volUp, volDown, mute,
  slower, faster, normalSpeed, slowerFine, fasterFine,
  nextFrame, prevFrame, next, previous,
  cycleAudio, cycleSubtitle, subDelayMinus, subDelayPlus,
  audioDelayMinus, audioDelayPlus,
  aspectRatio, zoom, rotate, deinterlace, snapshot,
  loop, abRepeat, showTime,
  openFile, openUrl, onlineSubtitles, aiTranslate, couplePanel,
  nightMode, dialogueBoost, equalizer, settings, help, quit,
  playlist, mediaInfo, jumpToTime, openFolder, alwaysOnTop,
  onlineServices, nextChapter, prevChapter, contextMenu,
  jump0, jump1, jump2, jump3, jump4, jump5, jump6, jump7, jump8, jump9,
}

class KeyBinding {
  const KeyBinding(this.key, this.action, this.label,
      {this.ctrl = false, this.shift = false, this.alt = false});

  final LogicalKeyboardKey key;
  final CapAction action;
  final String label;
  final bool ctrl, shift, alt;

  String get keys {
    final k = <String>[if (ctrl) 'Ctrl', if (alt) 'Alt', if (shift) 'Shift', _name(key)];
    return k.join(' + ');
  }

  static String _name(LogicalKeyboardKey k) => {
        LogicalKeyboardKey.space: 'Space',
        LogicalKeyboardKey.arrowLeft: '←',
        LogicalKeyboardKey.arrowRight: '→',
        LogicalKeyboardKey.arrowUp: '↑',
        LogicalKeyboardKey.arrowDown: '↓',
        LogicalKeyboardKey.escape: 'Esc',
        LogicalKeyboardKey.enter: 'Enter',
        LogicalKeyboardKey.bracketLeft: '[',
        LogicalKeyboardKey.bracketRight: ']',
        LogicalKeyboardKey.equal: '=',
        LogicalKeyboardKey.minus: '-',
        LogicalKeyboardKey.add: '+',
        LogicalKeyboardKey.f1: 'F1',
        LogicalKeyboardKey.f11: 'F11',
        LogicalKeyboardKey.pageUp: 'PgUp',
        LogicalKeyboardKey.pageDown: 'PgDn',
        LogicalKeyboardKey.contextMenu: 'Menu',
        LogicalKeyboardKey.mediaPlayPause: 'Media Play/Pause',
        LogicalKeyboardKey.mediaTrackNext: 'Media Next',
        LogicalKeyboardKey.mediaTrackPrevious: 'Media Prev',
      }[k] ??
      k.keyLabel.toUpperCase();
}

/// Default bindings, modelled on VLC's defaults, plus CAP extras.
const List<KeyBinding> defaultBindings = [
  // Playback
  KeyBinding(LogicalKeyboardKey.space, CapAction.playPause, 'Play / pause'),
  KeyBinding(LogicalKeyboardKey.mediaPlayPause, CapAction.playPause, 'Play / pause'),
  KeyBinding(LogicalKeyboardKey.keyS, CapAction.stop, 'Stop'),
  KeyBinding(LogicalKeyboardKey.keyN, CapAction.next, 'Next in playlist'),
  KeyBinding(LogicalKeyboardKey.keyP, CapAction.previous, 'Previous in playlist'),
  KeyBinding(LogicalKeyboardKey.mediaTrackNext, CapAction.next, 'Next in playlist'),
  KeyBinding(LogicalKeyboardKey.mediaTrackPrevious, CapAction.previous, 'Previous in playlist'),
  KeyBinding(LogicalKeyboardKey.keyE, CapAction.nextFrame, 'Next frame'),
  KeyBinding(LogicalKeyboardKey.keyE, CapAction.prevFrame, 'Previous frame', shift: true),
  KeyBinding(LogicalKeyboardKey.keyL, CapAction.loop, 'Loop: off / one / all'),
  KeyBinding(LogicalKeyboardKey.keyX, CapAction.abRepeat, 'A-B repeat (set A, set B, clear)'),
  KeyBinding(LogicalKeyboardKey.keyT, CapAction.showTime, 'Show time'),
  // Seeking
  KeyBinding(LogicalKeyboardKey.arrowLeft, CapAction.seekBack10, 'Back 10 s'),
  KeyBinding(LogicalKeyboardKey.arrowRight, CapAction.seekFwd10, 'Forward 10 s'),
  KeyBinding(LogicalKeyboardKey.arrowLeft, CapAction.seekBack3, 'Back 3 s', shift: true),
  KeyBinding(LogicalKeyboardKey.arrowRight, CapAction.seekFwd3, 'Forward 3 s', shift: true),
  KeyBinding(LogicalKeyboardKey.arrowLeft, CapAction.seekBack10, 'Back 10 s', alt: true),
  KeyBinding(LogicalKeyboardKey.arrowRight, CapAction.seekFwd10, 'Forward 10 s', alt: true),
  KeyBinding(LogicalKeyboardKey.arrowLeft, CapAction.seekBack60, 'Back 1 min', ctrl: true),
  KeyBinding(LogicalKeyboardKey.arrowRight, CapAction.seekFwd60, 'Forward 1 min', ctrl: true),
  KeyBinding(LogicalKeyboardKey.arrowLeft, CapAction.seekBack300, 'Back 5 min', ctrl: true, alt: true),
  KeyBinding(LogicalKeyboardKey.arrowRight, CapAction.seekFwd300, 'Forward 5 min', ctrl: true, alt: true),
  KeyBinding(LogicalKeyboardKey.digit0, CapAction.jump0, 'Jump to 0%'),
  KeyBinding(LogicalKeyboardKey.digit1, CapAction.jump1, 'Jump to 10%'),
  KeyBinding(LogicalKeyboardKey.digit2, CapAction.jump2, 'Jump to 20%'),
  KeyBinding(LogicalKeyboardKey.digit3, CapAction.jump3, 'Jump to 30%'),
  KeyBinding(LogicalKeyboardKey.digit4, CapAction.jump4, 'Jump to 40%'),
  KeyBinding(LogicalKeyboardKey.digit5, CapAction.jump5, 'Jump to 50%'),
  KeyBinding(LogicalKeyboardKey.digit6, CapAction.jump6, 'Jump to 60%'),
  KeyBinding(LogicalKeyboardKey.digit7, CapAction.jump7, 'Jump to 70%'),
  KeyBinding(LogicalKeyboardKey.digit8, CapAction.jump8, 'Jump to 80%'),
  KeyBinding(LogicalKeyboardKey.digit9, CapAction.jump9, 'Jump to 90%'),
  // Speed
  KeyBinding(LogicalKeyboardKey.bracketLeft, CapAction.slower, 'Slower (-0.25x)'),
  KeyBinding(LogicalKeyboardKey.bracketRight, CapAction.faster, 'Faster (+0.25x)'),
  KeyBinding(LogicalKeyboardKey.minus, CapAction.slowerFine, 'Slower (fine, -0.05x)'),
  KeyBinding(LogicalKeyboardKey.equal, CapAction.normalSpeed, 'Normal speed'),
  KeyBinding(LogicalKeyboardKey.add, CapAction.fasterFine, 'Faster (fine, +0.05x)'),
  KeyBinding(LogicalKeyboardKey.equal, CapAction.fasterFine, 'Faster (fine, +0.05x)', shift: true),
  // Volume
  KeyBinding(LogicalKeyboardKey.arrowUp, CapAction.volUp, 'Volume up'),
  KeyBinding(LogicalKeyboardKey.arrowDown, CapAction.volDown, 'Volume down'),
  KeyBinding(LogicalKeyboardKey.arrowUp, CapAction.volUp, 'Volume up', ctrl: true),
  KeyBinding(LogicalKeyboardKey.arrowDown, CapAction.volDown, 'Volume down', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyM, CapAction.mute, 'Mute'),
  // Tracks & sync
  KeyBinding(LogicalKeyboardKey.keyB, CapAction.cycleAudio, 'Cycle audio track'),
  KeyBinding(LogicalKeyboardKey.keyV, CapAction.cycleSubtitle, 'Cycle subtitle track'),
  KeyBinding(LogicalKeyboardKey.keyG, CapAction.subDelayMinus, 'Subtitle delay -50 ms'),
  KeyBinding(LogicalKeyboardKey.keyH, CapAction.subDelayPlus, 'Subtitle delay +50 ms'),
  KeyBinding(LogicalKeyboardKey.keyJ, CapAction.audioDelayMinus, 'Audio delay -50 ms'),
  KeyBinding(LogicalKeyboardKey.keyK, CapAction.audioDelayPlus, 'Audio delay +50 ms'),
  // Video
  KeyBinding(LogicalKeyboardKey.keyF, CapAction.fullscreen, 'Toggle fullscreen'),
  KeyBinding(LogicalKeyboardKey.f11, CapAction.fullscreen, 'Toggle fullscreen'),
  KeyBinding(LogicalKeyboardKey.enter, CapAction.fullscreen, 'Toggle fullscreen', alt: true),
  KeyBinding(LogicalKeyboardKey.escape, CapAction.exitFullscreen, 'Leave fullscreen'),
  KeyBinding(LogicalKeyboardKey.keyA, CapAction.aspectRatio, 'Cycle aspect ratio'),
  KeyBinding(LogicalKeyboardKey.keyZ, CapAction.zoom, 'Cycle zoom'),
  KeyBinding(LogicalKeyboardKey.keyR, CapAction.rotate, 'Rotate 90°', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyD, CapAction.deinterlace, 'Toggle deinterlace', shift: true),
  KeyBinding(LogicalKeyboardKey.keyS, CapAction.snapshot, 'Take snapshot', shift: true),
  // App
  KeyBinding(LogicalKeyboardKey.keyO, CapAction.openFile, 'Open file(s)', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyN, CapAction.openUrl, 'Open network stream', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyP, CapAction.settings, 'Preferences', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyE, CapAction.equalizer, 'Effects & equalizer', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyQ, CapAction.quit, 'Quit', ctrl: true),
  KeyBinding(LogicalKeyboardKey.f1, CapAction.help, 'Keyboard shortcuts'),
  // CAP extras
  KeyBinding(LogicalKeyboardKey.keyD, CapAction.couplePanel, 'Couple / group mode (2-8 headphones)'),
  KeyBinding(LogicalKeyboardKey.keyU, CapAction.onlineSubtitles, 'Find subtitles online', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyY, CapAction.aiTranslate, 'AI translation to Malayalam on/off'),
  KeyBinding(LogicalKeyboardKey.keyW, CapAction.nightMode, 'Night mode (even out loud/quiet)'),
  KeyBinding(LogicalKeyboardKey.keyQ, CapAction.dialogueBoost, 'Dialogue boost'),
  KeyBinding(LogicalKeyboardKey.keyO, CapAction.onlineServices, 'Online services (subtitles, translation)', ctrl: true, shift: true),
  // More VLC-style tools
  KeyBinding(LogicalKeyboardKey.keyL, CapAction.playlist, 'Playlist', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyI, CapAction.mediaInfo, 'Media information', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyT, CapAction.jumpToTime, 'Jump to time', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyF, CapAction.openFolder, 'Open folder', ctrl: true),
  KeyBinding(LogicalKeyboardKey.keyT, CapAction.alwaysOnTop, 'Always on top', ctrl: true, alt: true),
  KeyBinding(LogicalKeyboardKey.pageDown, CapAction.nextChapter, 'Next chapter'),
  KeyBinding(LogicalKeyboardKey.pageUp, CapAction.prevChapter, 'Previous chapter'),
  KeyBinding(LogicalKeyboardKey.contextMenu, CapAction.contextMenu, 'Options menu'),
];

/// Finds the action for a key event, honouring modifiers exactly.
CapAction? actionFor(KeyEvent e) {
  if (e is! KeyDownEvent && e is! KeyRepeatEvent) return null;
  final hw = HardwareKeyboard.instance;
  for (final b in defaultBindings) {
    if (b.key == e.logicalKey &&
        b.ctrl == hw.isControlPressed &&
        b.shift == hw.isShiftPressed &&
        b.alt == hw.isAltPressed) {
      return b.action;
    }
  }
  return null;
}
