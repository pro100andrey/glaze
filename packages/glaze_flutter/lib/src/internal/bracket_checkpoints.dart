/// 64-line rainbow bracket nesting depth checkpoints for virtualized code.
library;

import 'dart:typed_data';

import 'package:glaze/glaze.dart';

import '../span/span_builder.dart';

/// Tracks multi-line rainbow bracket nesting depth at 64-line intervals
/// (`cp = line >>> 6`) with a sequential scan cursor for O(1) visible-row
/// traversal.
final class BracketCheckpoints {
  var _checkpoints = Int32List(1);
  var _known = 1;
  var _cursorLine = 0;
  var _cursorDepth = 0;

  /// Whether only the initial checkpoint at line `0` is currently known.
  bool get isFresh => _known == 1;

  /// Clears all checkpoints and resets the sequential cursor.
  void reset() {
    _checkpoints = Int32List(1);
    _known = 1;
    _cursorLine = 0;
    _cursorDepth = 0;
  }

  /// Forgets the sequential cursor, keeping the checkpoints.
  void resetCursor() {
    _cursorLine = 0;
    _cursorDepth = 0;
  }

  /// Invalidates checkpoints and cursor state affected by an edit at [line].
  void invalidateFrom(int line) {
    final keep = (line >>> 6) + 1;
    if (keep < _known) {
      _known = keep;
    }
    if (_cursorLine > line) {
      _cursorLine = 0;
      _cursorDepth = 0;
    }
  }

  /// Whether checkpoints cover every line in a [lineCount]-line document.
  bool isCompleteFor(int lineCount) {
    final total = lineCount <= 0 ? 1 : ((lineCount - 1) >>> 6) + 1;
    return _known >= total;
  }

  /// Whether the checkpoint covering [line] has already been computed.
  bool covers(int line) => (line >>> 6) < _known;

  /// Advances up to [maxCheckpoints] unknown checkpoints, returning `true` if
  /// any new checkpoint was computed.
  bool advance(
    GlazeSpanBuilder builder,
    int lineCount,
    int maxCheckpoints,
    Highlighted? snap,
    Highlighter? highlighter,
  ) {
    if (lineCount <= 0 || (snap == null && highlighter == null)) {
      return false;
    }
    final totalCheckpoints = ((lineCount - 1) >>> 6) + 1;
    _ensureCapacity(totalCheckpoints);
    var advanced = 0;
    while (_known < totalCheckpoints && advanced < maxCheckpoints) {
      final cp = _known;
      final startLine = (cp - 1) << 6;
      final endLine = cp << 6;
      var depth = _checkpoints[cp - 1];
      for (var ln = startLine; ln < endLine; ln++) {
        depth = snap != null
            ? builder.advanceHighlightedBracketDepth(snap, ln, depth)
            : builder.advanceHighlighterBracketDepth(highlighter!, ln, depth);
      }
      _checkpoints[cp] = depth;
      _known++;
      advanced++;
    }
    return advanced > 0;
  }

  /// Returns the rainbow bracket nesting depth immediately before [line].
  ///
  /// Requires [covers] to be `true` for [line].
  int depthBefore(
    GlazeSpanBuilder builder,
    int line,
    Highlighted? snap,
    Highlighter? highlighter,
  ) {
    final cp = line >>> 6;
    final cpStartLine = cp << 6;
    int startDepth;
    int scanFrom;
    if (_cursorLine >= cpStartLine && _cursorLine <= line) {
      startDepth = _cursorDepth;
      scanFrom = _cursorLine;
    } else {
      startDepth = _checkpoints[cp];
      scanFrom = cpStartLine;
    }
    for (var ln = scanFrom; ln < line; ln++) {
      startDepth = snap != null
          ? builder.advanceHighlightedBracketDepth(snap, ln, startDepth)
          : builder.advanceHighlighterBracketDepth(
              highlighter!,
              ln,
              startDepth,
            );
    }
    return startDepth;
  }

  /// Records the ending depth immediately after [line] for the next sequential
  /// row build.
  void recordCursor(int line, int endDepth) {
    _cursorLine = line + 1;
    _cursorDepth = endDepth;
  }

  void _ensureCapacity(int required) {
    if (_checkpoints.length >= required) {
      return;
    }
    var nextLen = _checkpoints.length * 2;
    if (nextLen < required) {
      nextLen = required;
    }
    final grown = Int32List(nextLen)..setRange(0, _known, _checkpoints);
    _checkpoints = grown;
  }
}
