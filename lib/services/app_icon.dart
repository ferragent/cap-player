import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import '../core/theme.dart';

/// Changes the app icon to match the chosen logo colours, like Telegram's
/// app-icon picker.
///
/// * Windows: the window / taskbar icon is redrawn in the new colours. (The
///   icon of the .exe file and Start-menu shortcut stays the original one.)
/// * Android: the launcher icon switches between built-in variants
///   (activity aliases). A custom colour uses the closest built-in one.
/// * iOS: not supported yet; the in-app logo still follows the colours.
class AppIcon {
  static const _channel = MethodChannel('cap/app_icon');

  /// Icon ids that exist as Android launcher variants.
  static const androidVariants = ['cap', 'sunset', 'ocean', 'violet', 'emerald', 'crimson', 'gold', 'mono'];

  static Future<void> apply(CapPalette palette) async {
    try {
      if (Platform.isWindows) {
        await _applyWindows(palette);
      } else if (Platform.isAndroid) {
        await _channel.invokeMethod('setIcon', {'id': nearestVariant(palette)});
      }
    } catch (e) {
      debugPrint('App icon change failed: $e');
    }
  }

  /// Picks the built-in variant closest in hue to [palette].
  static String nearestVariant(CapPalette palette) {
    if (androidVariants.contains(palette.id)) return palette.id;
    final want = HSLColor.fromColor(palette.accent);
    String best = 'cap';
    var bestD = double.infinity;
    for (final pal in capPalettes) {
      final h = HSLColor.fromColor(pal.accent);
      final dh = ((h.hue - want.hue).abs() % 360);
      final d = (dh > 180 ? 360 - dh : dh) + (h.saturation - want.saturation).abs() * 200;
      if (d < bestD) {
        bestD = d;
        best = pal.id;
      }
    }
    return best;
  }

  static Future<void> _applyWindows(CapPalette palette) async {
    final png = await renderLogoPng(palette, 256);
    final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'icons'));
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'cap_${palette.id}_${palette.accent.toARGB32().toRadixString(16)}.ico'));
    if (!await file.exists()) await file.writeAsBytes(pngToIco(png, 256));
    await windowManager.setIcon(file.path);
  }

  /// Draws the logo tile in [palette] colours and returns PNG bytes.
  static Future<Uint8List> renderLogoPng(CapPalette palette, int size) async {
    final data = await rootBundle.load('assets/icon/cap_icon_foreground.png');
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final symbol = (await codec.getNextFrame()).image;

    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final s = size.toDouble();
    final rect = Rect.fromLTWH(0, 0, s, s);
    final rr = RRect.fromRectAndRadius(rect, Radius.circular(s * 0.22));
    c.drawRRect(
      rr,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette.gradient,
          stops: const [0, .6, 1],
        ).createShader(rect),
    );
    // Foreground art fills 62% of its canvas; the tile shows it at 92%.
    final scale = .92 / .62;
    final d = s * scale;
    c.drawImageRect(
      symbol,
      Rect.fromLTWH(0, 0, symbol.width.toDouble(), symbol.height.toDouble()),
      Rect.fromLTWH((s - d) / 2, (s - d) / 2, d, d),
      Paint()..filterQuality = FilterQuality.high,
    );
    final img = await rec.endRecording().toImage(size, size);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    return bytes!.buffer.asUint8List();
  }
}

/// Wraps a PNG in a single-image .ico container (PNG-in-ICO, Windows Vista+).
Uint8List pngToIco(Uint8List png, int size) {
  final b = BytesBuilder();
  final h = ByteData(22);
  h.setUint16(0, 0, Endian.little); // reserved
  h.setUint16(2, 1, Endian.little); // type: icon
  h.setUint16(4, 1, Endian.little); // one image
  h.setUint8(6, size >= 256 ? 0 : size); // width (0 = 256)
  h.setUint8(7, size >= 256 ? 0 : size); // height
  h.setUint8(8, 0); // palette
  h.setUint8(9, 0); // reserved
  h.setUint16(10, 1, Endian.little); // planes
  h.setUint16(12, 32, Endian.little); // bits per pixel
  h.setUint32(14, png.length, Endian.little);
  h.setUint32(18, 22, Endian.little); // offset of image data
  b.add(h.buffer.asUint8List());
  b.add(png);
  return b.toBytes();
}
