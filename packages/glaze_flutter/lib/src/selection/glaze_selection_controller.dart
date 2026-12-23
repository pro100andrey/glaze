/// Selection state controller for virtualized code lists inside
/// `SelectionArea`.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'glaze_selectable_line.dart';

/// A UTF-16 position within a line-indexed document.
typedef GlazeTextPosition = ({int line, int column});

bool _isBefore(GlazeTextPosition a, GlazeTextPosition b) =>
    a.line < b.line || (a.line == b.line && a.column < b.column);

bool _isWordUnit(int unit) {
  if ((unit >= 0x41 && unit <= 0x5A) ||
      (unit >= 0x61 && unit <= 0x7A) ||
      (unit >= 0x30 && unit <= 0x39) ||
      unit == 0x5F) {
    return true;
  }
  return unit >= 0xC0;
}

TextRange _wordAround(String text, int offset) {
  if (text.isEmpty) {
    return const TextRange.collapsed(0);
  }
  final at = offset.clamp(0, text.length - 1);
  final first = text.codeUnitAt(at);
  final isSpace = first == 0x20 || first == 0x09;
  final isWord = _isWordUnit(first);
  if (!isSpace && !isWord) {
    return TextRange(start: at, end: at + 1);
  }
  bool same(int idx) {
    final u = text.codeUnitAt(idx);
    return isWord ? _isWordUnit(u) : (u == 0x20 || u == 0x09);
  }

  var start = at;
  var end = at + 1;
  while (start > 0 && same(start - 1)) {
    start--;
  }
  while (end < text.length && same(end)) {
    end++;
  }
  return TextRange(start: start, end: end);
}

/// Manages text selection state across both mounted and unmounted rows of a
/// virtualized code view.
///
/// Columns are those of the source text, which `lineTextOf` returns: a tab is
/// one column however wide it is drawn.
///
/// A row for which `hasTextOf` is `false`, such as the head of a part of a diff
/// or the empty half of a side by side row, is not part of the document:
/// neither it nor its line break is selected, counted, or copied.
final class GlazeSelectionController extends ChangeNotifier {
  /// Creates a selection controller backed by `lineCount` and `lineTextOf`.
  ///
  /// Supply `lineLengthOf` to compute `contentLength` and
  /// `selectedContentRange` without allocating per-line [String] objects. It
  /// returns the length of what `lineTextOf` returns, so the length of the
  /// source text and not of the drawn line.
  ///
  /// Without `hasTextOf` every line has text.
  GlazeSelectionController({
    required this._lineCount,
    required this._lineTextOf,
    this._lineLengthOf,
    this._hasTextOf,
  });

  int _lineCount;
  String Function(int line) _lineTextOf;
  int Function(int line)? _lineLengthOf;
  bool Function(int line)? _hasTextOf;
  int? _cachedContentLength;
  (GlazeTextPosition, GlazeTextPosition)? _cachedRangeKey;
  SelectedContentRange? _cachedSelectedRange;
  GlazeTextPosition? _start;
  GlazeTextPosition? _end;
  (GlazeTextPosition, GlazeTextPosition)? _seed;
  final _mounted = <RenderGlazeSelectableLine>{};
  var _notifyScheduled = false;
  var _disposed = false;

  /// Currently attached row render objects (package-internal).
  Iterable<RenderGlazeSelectableLine> get mountedRows => _mounted;

  /// Registers an attached selectable row render object (package-internal).
  void attachRow(RenderGlazeSelectableLine row) {
    _mounted.add(row);
  }

  /// Removes a detached selectable row render object (package-internal).
  void detachRow(RenderGlazeSelectableLine row) {
    _mounted.remove(row);
  }

  /// Number of lines in the attached document.
  int get lineCount => _lineCount;

  /// Whether [line] has text to select (package-internal).
  bool hasText(int line) {
    final has = _hasTextOf;
    return has == null || line < 0 || line >= _lineCount || has(line);
  }

  String _textOf(int line) => hasText(line) ? _lineTextOf(line) : '';

  /// What [line] adds to the document: its text and a line break.
  int _spanOfLine(int line) => hasText(line) ? _lengthOfLine(line) + 1 : 0;

  int _lengthOfLine(int line) {
    if (!hasText(line)) {
      return 0;
    }
    final lenFn = _lineLengthOf;
    return lenFn != null ? lenFn(line) : _lineTextOf(line).length;
  }

  /// Total UTF-16 length of all lines plus line separators, cached per source
  /// update and zero-allocation when `lineLengthOf` is provided.
  int get contentLength {
    final cached = _cachedContentLength;
    if (cached != null) {
      return cached;
    }
    var total = 0;
    for (var i = 0; i < _lineCount; i++) {
      total += _spanOfLine(i);
    }
    return _cachedContentLength = total;
  }

  /// Selected character range in document UTF-16 offsets, computed in a single
  /// pass without allocating line strings when `lineLengthOf` is provided.
  SelectedContentRange? get selectedContentRange {
    final ordered = selectionRange;
    if (ordered == null) {
      return null;
    }
    if (_cachedRangeKey == ordered && _cachedSelectedRange != null) {
      return _cachedSelectedRange;
    }
    final (low, high) = ordered;
    var sum = 0;
    final limitLow = math.min(low.line, _lineCount);
    for (var i = 0; i < limitLow; i++) {
      sum += _spanOfLine(i);
    }
    final startOffset = sum + (hasText(low.line) ? low.column : 0);
    final limitHigh = math.min(high.line, _lineCount);
    for (var i = limitLow; i < limitHigh; i++) {
      sum += _spanOfLine(i);
    }
    final endOffset = sum + (hasText(high.line) ? high.column : 0);
    _cachedRangeKey = ordered;
    return _cachedSelectedRange = SelectedContentRange(
      startOffset: startOffset,
      endOffset: endOffset,
    );
  }

  /// Updates the attached document source and clears any out-of-range edges.
  ///
  /// The source is replaced whole: a callback left out here is not kept from
  /// before.
  ///
  /// Notifications triggered while Flutter is in a build/layout frame are
  /// deferred until a post-frame callback.
  void updateSource({
    required int lineCount,
    required String Function(int line) lineTextOf,
    int Function(int line)? lineLengthOf,
    bool Function(int line)? hasTextOf,
  }) {
    // Which rows are painted as selected may have changed.
    if (hasSelection && (hasTextOf != null || _hasTextOf != null)) {
      for (final row in _mounted) {
        row.markNeedsPaint();
      }
    }
    _hasTextOf = hasTextOf;
    final contentChanged = (_lineCount == 0) != (lineCount == 0);
    _lineCount = lineCount;
    _lineTextOf = lineTextOf;
    _lineLengthOf = lineLengthOf;
    _cachedContentLength = null;
    _cachedRangeKey = null;
    _cachedSelectedRange = null;
    // `SelectionArea` registers a selectable only while it has content, and
    // learns of a change only through a notification.
    if (contentChanged) {
      _scheduleNotifySelection();
    }
    if (_start != null && _end != null) {
      if (lineCount == 0 ||
          _start!.line >= lineCount ||
          _end!.line >= lineCount) {
        _start = null;
        _end = null;
        _seed = null;
        _scheduleNotifySelection();
      }
    }
  }

  /// Whether a non-empty range is currently selected.
  bool get hasSelection => _start != null && _end != null && _start != _end;

  /// Ordered `(start, end)` bounds of the active selection, or `null`.
  (GlazeTextPosition, GlazeTextPosition)? get selectionRange {
    final a = _start;
    final b = _end;
    if (a == null || b == null || a == b) {
      return null;
    }
    return _isBefore(b, a) ? (b, a) : (a, b);
  }

  /// Selected text read directly from the backing document, covering off-screen
  /// unmounted lines and never including gutter digits or rows without text.
  String get selectedText {
    final ordered = selectionRange;
    if (ordered == null) {
      return '';
    }
    final (low, high) = ordered;
    final out = StringBuffer();
    for (var line = low.line; line <= high.line && line < _lineCount; line++) {
      if (!hasText(line)) {
        continue;
      }
      final text = _lineTextOf(line);
      final from = line == low.line ? math.min(low.column, text.length) : 0;
      final to = line == high.line
          ? math.min(high.column, text.length)
          : text.length + 1;
      if (to > from) {
        out.write(text.substring(from, math.min(to, text.length)));
      }
      if (to > text.length && line + 1 < _lineCount) {
        out.write('\n');
      }
    }
    return out.toString();
  }

  /// Returns the selected UTF-16 range on [line], or `null` if unselected.
  ///
  /// An `end` equal to `lineLength + 1` indicates the trailing line break is
  /// selected too. A row without text has no range.
  TextRange? rangeForLine(int line, int lineLength) {
    final ordered = selectionRange;
    if (ordered == null || !hasText(line)) {
      return null;
    }
    final (low, high) = ordered;
    if (line < low.line || line > high.line) {
      return null;
    }
    final start = line == low.line ? low.column : 0;
    final end = line == high.line ? high.column : lineLength + 1;
    return start < end ? TextRange(start: start, end: end) : null;
  }

  /// Selects every character of every line in the attached document.
  void selectAll() {
    if (_lineCount == 0) {
      return;
    }
    final lastLine = _lineCount - 1;
    final lastLen = _lengthOfLine(lastLine);
    _seed = null;
    _set((line: 0, column: 0), (line: lastLine, column: lastLen));
  }

  /// Clears the active selection.
  void clear() {
    _seed = null;
    _set(null, null);
  }

  /// Sets an explicit selection between [start] and [end].
  void setSelection(GlazeTextPosition start, GlazeTextPosition end) {
    _seed = null;
    _set(start, end);
  }

  /// Selects the word or line/paragraph surrounding [p] (package-internal).
  void takeSelection(GlazeTextPosition p, TextGranularity granularity) {
    if (p.line < 0 || p.line >= _lineCount) {
      return;
    }
    final range = _unitAt(p, granularity);
    final a = (line: p.line, column: range.start);
    final b = (line: p.line, column: range.end);
    _seed = (a, b);
    _set(a, b);
  }

  /// The word or the whole line at [p]; nothing on a row without text.
  TextRange _unitAt(GlazeTextPosition p, TextGranularity granularity) {
    if (!hasText(p.line)) {
      return const TextRange.collapsed(0);
    }
    final text = _lineTextOf(p.line);
    return granularity == TextGranularity.word
        ? _wordAround(text, p.column)
        : TextRange(start: 0, end: text.length + 1);
  }

  /// Updates the starting drag edge to [p] (package-internal).
  void dragSelectionStart(GlazeTextPosition p) {
    _seed = null;
    _set(p, _end ?? p);
  }

  /// Updates the ending drag edge to [p] at [granularity] (package-internal).
  void dragSelectionEnd(GlazeTextPosition p, TextGranularity granularity) {
    final seed = _seed;
    if (seed == null ||
        granularity == TextGranularity.character ||
        p.line < 0 ||
        p.line >= _lineCount) {
      _set(_start ?? p, p);
      return;
    }
    final range = _unitAt(p, granularity);
    final lo = (line: p.line, column: range.start);
    final hi = (line: p.line, column: range.end);
    if (_isBefore(lo, seed.$1)) {
      _set(seed.$2, lo);
    } else {
      _set(seed.$1, hi);
    }
  }

  /// Extends the active edge using [move] (package-internal).
  void extendSelection({
    required bool isEnd,
    required GlazeTextPosition Function(GlazeTextPosition) move,
  }) {
    final edge = isEnd ? _end : _start;
    if (edge == null) {
      return;
    }
    _seed = null;
    final moved = move(edge);
    _set(isEnd ? _start : moved, isEnd ? moved : _end);
  }

  /// Moves [p] horizontally by [by] in direction [forward] (package-internal).
  GlazeTextPosition movePosition(
    GlazeTextPosition p, {
    required bool forward,
    required TextGranularity by,
  }) {
    if (_lineCount == 0) {
      return p;
    }
    final clampedLine = p.line.clamp(0, _lineCount - 1);
    switch (by) {
      case TextGranularity.document:
        final last = _lineCount - 1;
        return forward
            ? (line: last, column: _lengthOfLine(last))
            : (line: 0, column: 0);
      case TextGranularity.line || TextGranularity.paragraph:
        return (line: p.line, column: forward ? _lengthOfLine(clampedLine) : 0);
      case TextGranularity.word when forward:
        final text = _textOf(clampedLine);
        if (p.column < text.length) {
          return (line: p.line, column: _wordAround(text, p.column).end);
        }
        final nextLine = p.line + 1;
        return nextLine >= _lineCount ? p : (line: nextLine, column: 0);
      case TextGranularity.word:
        if (p.column > 0) {
          final text = _textOf(clampedLine);
          return (line: p.line, column: _wordAround(text, p.column - 1).start);
        }
        final prevLine = p.line - 1;
        return prevLine < 0
            ? p
            : (line: prevLine, column: _lengthOfLine(prevLine));
      case TextGranularity.character:
        final text = _textOf(clampedLine);
        if (forward && p.column < text.length) {
          return (line: p.line, column: _stepCodePoint(text, p.column, 1));
        }
        if (!forward && p.column > 0) {
          return (line: p.line, column: _stepCodePoint(text, p.column, -1));
        }
        final nextLine = p.line + (forward ? 1 : -1);
        if (nextLine < 0 || nextLine >= _lineCount) {
          return p;
        }
        return (
          line: nextLine,
          column: forward ? 0 : _lengthOfLine(nextLine),
        );
    }
  }

  /// Extends the active edge vertically by one line (package-internal).
  void moveVerticalSelection({required bool down, required bool isEnd}) {
    extendSelection(
      isEnd: isEnd,
      move: (edge) {
        final nextLine = edge.line + (down ? 1 : -1);
        if (nextLine < 0 || nextLine >= _lineCount) {
          return edge;
        }
        final len = _lengthOfLine(nextLine);
        return (line: nextLine, column: math.min(edge.column, len));
      },
    );
  }

  /// Notifies selection listeners after a scroll tick (package-internal).
  void notifyScroll() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  static int _stepCodePoint(String text, int offset, int step) {
    final to = offset + step;
    final inPair =
        to > 0 &&
        to < text.length &&
        text.codeUnitAt(to) & 0xFC00 == 0xDC00 &&
        text.codeUnitAt(to - 1) & 0xFC00 == 0xD800;
    return inPair ? to + step : to;
  }

  void _set(GlazeTextPosition? start, GlazeTextPosition? end) {
    if (_start == start && _end == end) {
      return;
    }
    _start = start;
    _end = end;
    _cachedRangeKey = null;
    _cachedSelectedRange = null;
    _notifySelection();
  }

  void _scheduleNotifySelection() {
    if (_disposed || _notifyScheduled) {
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      _notifyScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _notifyScheduled = false;
        if (!_disposed) {
          _notifySelection();
        }
      });
    } else {
      _notifySelection();
    }
  }

  void _notifySelection() {
    if (_disposed) {
      return;
    }
    for (final row in _mounted) {
      row.markNeedsPaint();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _mounted.clear();
    super.dispose();
  }
}
