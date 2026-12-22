/// Shared cached font metric resolution for code viewports and blocks.
library;

import 'package:flutter/widgets.dart';

/// Resolves and caches `(lineHeight, charAdvance)` for a
/// `(TextStyle, TextScaler)` pair so scrolling and rebuilds avoid repeated
/// `TextPainter` allocations.
final class GlazeTextMetricsCache {
  TextStyle? _style;
  TextScaler? _scaler;
  double _lineHeight = 0;
  double _charAdvance = 0;

  /// Returns cached `(lineHeight, charAdvance)`, re-measuring only when
  /// [style] or [scaler] changes.
  ({double lineHeight, double charAdvance}) resolve(
    TextStyle style,
    TextScaler scaler,
  ) {
    if (_style == style && _scaler == scaler) {
      return (lineHeight: _lineHeight, charAdvance: _charAdvance);
    }
    final heightPainter = TextPainter(
      text: TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final advancePainter = TextPainter(
      text: TextSpan(text: '0123456789', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    _style = style;
    _scaler = scaler;
    _lineHeight = heightPainter.height;
    _charAdvance = advancePainter.width / 10;
    heightPainter.dispose();
    advancePainter.dispose();
    return (lineHeight: _lineHeight, charAdvance: _charAdvance);
  }
}
