/// Widest-line tracking for horizontal panning without per-chunk rescans.
library;

import 'package:flutter/widgets.dart';

import '../span/span_builder.dart';

/// Tracks the widest lines of a source: the longest ASCII line in columns, and
/// the non-ASCII line with the largest estimated width, which is measured.
final class CodeExtent {
  /// Tab size the lines are drawn with; a [rescan] follows a change.
  var tabSize = 0;
  int? _measuredTabSize;
  var _ascii = 0;
  var _asciiLine = -1;
  var _wide = 0;
  var _wideLine = -1;
  String? _measuredText;
  TextStyle? _measuredStyle;
  TextScaler? _measuredScaler;
  var _measuredWidth = 0.0;

  /// Forgets everything and scans all [lineCount] lines.
  void rescan(
    int lineCount, {
    required int Function(int line) lengthOf,
    required bool Function(int line) isAscii,
    required String Function(int line) textOf,
  }) {
    _ascii = 0;
    _asciiLine = -1;
    _wide = 0;
    _wideLine = -1;
    _scan(0, lineCount, lengthOf, isAscii, textOf);
  }

  /// Accounts for lines `[start, end)` having been replaced by [inserted]
  /// lines. Returns `false` when a widest line shrank or vanished, in which
  /// case [rescan] is required.
  bool replace(
    int start,
    int end,
    int inserted, {
    required int Function(int line) lengthOf,
    required bool Function(int line) isAscii,
    required String Function(int line) textOf,
  }) {
    final lostAscii = _asciiLine >= start && _asciiLine < end;
    final lostWide = _wideLine >= start && _wideLine < end;
    final priorAscii = _ascii;
    final priorWide = _wide;
    final shift = inserted - (end - start);
    if (_asciiLine >= end) {
      _asciiLine += shift;
    }
    if (_wideLine >= end) {
      _wideLine += shift;
    }
    if (lostAscii) {
      _ascii = 0;
    }
    if (lostWide) {
      _wide = 0;
    }
    _scan(start, start + inserted, lengthOf, isAscii, textOf);
    return !(lostAscii && _ascii < priorAscii) &&
        !(lostWide && _wide < priorWide);
  }

  void _scan(
    int from,
    int to,
    int Function(int line) lengthOf,
    bool Function(int line) isAscii,
    String Function(int line) textOf,
  ) {
    final stops = GlazeTabStops(tabSize);
    // A code unit is at most two columns wide, and a tab at most its size.
    final most = tabSize > 1 ? tabSize : 1;
    final mostWide = tabSize > 2 ? tabSize : 2;
    for (var i = from; i < to; i++) {
      var length = lengthOf(i);
      if (length * most <= _ascii && length * mostWide <= _wide) {
        continue;
      }
      if (isAscii(i)) {
        if (tabSize > 0) {
          length = stops.drawnLength(textOf(i));
        }
        if (length > _ascii) {
          _ascii = length;
          _asciiLine = i;
        }
      } else {
        final columns = _columns(stops.drawnText(textOf(i)));
        if (columns > _wide) {
          _wide = columns;
          _wideLine = i;
        }
      }
    }
  }

  /// Width in logical pixels of the widest line, at least [minColumns] columns.
  double width({
    required double charAdvance,
    required TextStyle style,
    required TextScaler scaler,
    required String Function(int line) textOf,
    int minColumns = 80,
  }) {
    final columns = _ascii > minColumns ? _ascii : minColumns;
    final plain = columns * charAdvance;
    if (_wideLine < 0) {
      return plain;
    }
    final text = textOf(_wideLine);
    if (text != _measuredText ||
        style != _measuredStyle ||
        scaler != _measuredScaler ||
        tabSize != _measuredTabSize) {
      _measuredText = text;
      _measuredStyle = style;
      _measuredScaler = scaler;
      _measuredTabSize = tabSize;
      _measuredWidth = measureCodeWidth(
        GlazeTabStops(tabSize).drawnText(text),
        style,
        scaler,
      );
    }
    return _measuredWidth > plain ? _measuredWidth : plain;
  }

  /// Columns of [text], counting East Asian wide and supplementary-plane
  /// characters as two.
  static int _columns(String text) {
    var columns = text.length;
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      // A surrogate pair already counts two code units.
      if (unit >= 0x1100 &&
          (unit <= 0x115F ||
              (unit >= 0x2E80 && unit <= 0xA4CF) ||
              (unit >= 0xAC00 && unit <= 0xD7A3) ||
              (unit >= 0xF900 && unit <= 0xFAFF) ||
              (unit >= 0xFE30 && unit <= 0xFE4F) ||
              (unit >= 0xFF00 && unit <= 0xFF60) ||
              (unit >= 0xFFE0 && unit <= 0xFFE6))) {
        columns++;
      }
    }
    return columns;
  }
}

/// Laid-out width of the single code line [text].
double measureCodeWidth(String text, TextStyle style, TextScaler scaler) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}
