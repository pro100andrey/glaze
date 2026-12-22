/// Shared cached font metric resolution for code viewports and blocks.
library;

import 'package:flutter/widgets.dart';

/// The style `Text` paints a code row of [style] with in [context].
///
/// `Text` merges the ambient style and the text settings of the platform, so
/// rows measured without them come out taller or shorter than what they show.
TextStyle renderedCodeStyle(BuildContext context, TextStyle style) {
  var ambient = DefaultTextStyle.of(context).style;
  if (MediaQuery.boldTextOf(context)) {
    ambient = ambient.merge(const TextStyle(fontWeight: FontWeight.bold));
  }
  final rendered = ambient.merge(style);
  final height = MediaQuery.maybeLineHeightScaleFactorOverrideOf(context);
  final letterSpacing = MediaQuery.maybeLetterSpacingOverrideOf(context);
  final wordSpacing = MediaQuery.maybeWordSpacingOverrideOf(context);
  return height == null && letterSpacing == null && wordSpacing == null
      ? rendered
      : rendered.copyWith(
          height: height,
          letterSpacing: letterSpacing,
          wordSpacing: wordSpacing,
        );
}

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
