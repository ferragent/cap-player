import 'package:flutter/material.dart';

/// A colour theme, Telegram-style: an accent for the interface plus a
/// three-stop gradient used for the logo tile.
class CapPalette {
  const CapPalette(this.id, this.name, this.start, this.accent, this.end, {this.second});

  final String id;
  final String name;

  /// Gradient stops (top-left → bottom-right), like the logo.
  final Color start, accent, end;

  /// Secondary interface colour; defaults to the gradient start.
  final Color? second;
  Color get accent2 => second ?? start;

  List<Color> get gradient => [start, accent, end];

  /// Builds a palette from any colour picked on the hue wheel.
  factory CapPalette.custom(double hue) {
    Color hsl(double h, double s, double l) => HSLColor.fromAHSL(1, h % 360, s, l).toColor();
    return CapPalette('custom', 'Custom', hsl(hue + 25, .95, .62), hsl(hue, .9, .6), hsl(hue - 20, .7, .38));
  }
}

/// Built-in themes. "cap" matches the logo and is the default.
const capPalettes = <CapPalette>[
  CapPalette('cap', 'Cap (logo)', Color(0xFFFF7A1A), Color(0xFFFF4F8B), Color(0xFFB02070)),
  CapPalette('sunset', 'Sunset', Color(0xFFFFB020), Color(0xFFFF7A1A), Color(0xFFD9381E), second: Color(0xFFFF4F8B)),
  CapPalette('ocean', 'Ocean', Color(0xFF38E1FF), Color(0xFF2F8CFF), Color(0xFF1B2A9E)),
  CapPalette('violet', 'Violet', Color(0xFFE08CFF), Color(0xFF9B6BFF), Color(0xFF4C1D95)),
  CapPalette('emerald', 'Emerald', Color(0xFFA3F06B), Color(0xFF22C58B), Color(0xFF065F46)),
  CapPalette('crimson', 'Crimson', Color(0xFFFF8A65), Color(0xFFFF4757), Color(0xFF8B0F2E)),
  CapPalette('gold', 'Gold', Color(0xFFFFE27A), Color(0xFFF5B301), Color(0xFF9A4A00)),
  CapPalette('mono', 'Graphite', Color(0xFFF2F2F2), Color(0xFFB8BCC6), Color(0xFF3E4451)),
];

CapPalette paletteById(String id, {double customHue = 330}) {
  if (id == 'custom') return CapPalette.custom(customHue);
  return capPalettes.firstWhere((p) => p.id == id, orElse: () => capPalettes.first);
}

/// Screen backgrounds (Telegram's "night" variants).
enum CapBackground {
  dark('Dark', Color(0xFF0B0B0D), Color(0xFF121214)),
  black('Black (AMOLED)', Color(0xFF000000), Color(0xFF0A0A0A)),
  midnight('Midnight blue', Color(0xFF0B1020), Color(0xFF121A2E));

  const CapBackground(this.label, this.scaffold, this.surface);
  final String label;
  final Color scaffold, surface;

  static CapBackground byName(String n) =>
      values.firstWhere((b) => b.name == n, orElse: () => dark);
}

ThemeData buildCapTheme(CapPalette p, CapBackground bg) {
  final scheme = ColorScheme.fromSeed(
    seedColor: p.accent,
    brightness: Brightness.dark,
    primary: p.accent,
    secondary: p.accent2,
    surface: bg.surface,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: bg.scaffold,
    sliderTheme: const SliderThemeData(showValueIndicator: ShowValueIndicator.onDrag),
  );
}

/// The Cap logo (two headphones and a heart) on a gradient tile in any
/// palette. The white symbol is the same artwork as the app icon.
class CapLogo extends StatelessWidget {
  const CapLogo({super.key, required this.palette, this.size = 112, this.glow = true});

  final CapPalette palette;
  final double size;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette.gradient,
          stops: const [0, .6, 1],
        ),
        boxShadow: glow ? [BoxShadow(color: palette.accent.withValues(alpha: .35), blurRadius: size * .35)] : null,
      ),
      // The foreground art sits in a 62% safe zone; scale it to the 92% the tile uses.
      child: Transform.scale(
        scale: .92 / .62,
        child: Image.asset('assets/icon/cap_icon_foreground.png', filterQuality: FilterQuality.medium),
      ),
    );
  }
}
