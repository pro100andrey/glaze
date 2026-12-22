/// Nested bracket color palette for rainbow bracket highlighting.
library;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

/// Colors assigned by nesting depth to code brackets (`()`, `[]`, `{}`).
final class GlazeBracketPalette {
  /// Creates a palette cycling through [colors] and highlighting unmatched
  /// closing brackets with [unmatchedColor].
  const GlazeBracketPalette({
    required this.colors,
    this.unmatchedColor = const Color(0xFFE06C75),
  });

  /// Ordered bracket colors indexed modulo [colors] length.
  final List<Color> colors;

  /// Color applied to unmatched closing brackets when depth drops below zero.
  final Color unmatchedColor;

  /// Default dark rainbow bracket palette.
  static const dark = GlazeBracketPalette(
    colors: [
      Color(0xFFFFD700),
      Color(0xFFDA70D6),
      Color(0xFF179FFF),
      Color(0xFF56B6C2),
      Color(0xFF98C379),
      Color(0xFFE5C07B),
    ],
  );

  /// Default light rainbow bracket palette.
  static const light = GlazeBracketPalette(
    colors: [
      Color(0xFF0431FA),
      Color(0xFF319331),
      Color(0xFF7B3814),
      Color(0xFF0070C1),
      Color(0xFFAF00DB),
      Color(0xFF267F99),
    ],
    unmatchedColor: Color(0xFFCD3131),
  );

  /// Returns the color for non-negative nesting [depth].
  Color colorAt(int depth) {
    if (colors.isEmpty) {
      return unmatchedColor;
    }
    final mod = depth % colors.length;
    return colors[mod < 0 ? mod + colors.length : mod];
  }

  /// Linearly interpolates between two bracket palettes.
  static GlazeBracketPalette? lerp(
    GlazeBracketPalette? a,
    GlazeBracketPalette? b,
    double t,
  ) {
    if (identical(a, b)) {
      return a;
    }
    if (a == null) {
      return t == 1.0 ? b : null;
    }
    if (b == null) {
      return t == 0.0 ? a : null;
    }
    final lenA = a.colors.length;
    final lenB = b.colors.length;
    final maxLen = lenA > lenB ? lenA : lenB;
    final interpolated = List<Color>.generate(maxLen, (i) {
      final ca = i < lenA ? a.colors[i] : b.colors[i];
      final cb = i < lenB ? b.colors[i] : a.colors[i];
      return Color.lerp(ca, cb, t) ?? cb;
    }, growable: false);
    return GlazeBracketPalette(
      colors: interpolated,
      unmatchedColor:
          Color.lerp(a.unmatchedColor, b.unmatchedColor, t) ?? b.unmatchedColor,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is GlazeBracketPalette &&
        other.unmatchedColor == unmatchedColor &&
        listEquals(other.colors, colors);
  }

  @override
  int get hashCode => Object.hash(unmatchedColor, Object.hashAll(colors));
}
