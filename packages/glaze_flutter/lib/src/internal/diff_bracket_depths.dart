/// Rainbow bracket nesting depths of the lines of a diff.
library;

import 'dart:typed_data';

import 'package:glaze/diff.dart';

import '../span/span_builder.dart';

/// The bracket depth before each line of [diff], counted when it is asked for.
///
/// A removed line is counted in the old file only and an added one in the new
/// file only: together they would count a changed line twice. A line of both
/// has the depth of the new file. Each hunk starts anew, as its colors do, so
/// only the lines from its header to the asked one are read, each of them once.
final class DiffBracketDepths {
  /// Creates the depths of [diff] without reading a line.
  DiffBracketDepths(this.diff)
    : _old = Int32List(diff.lineCount),
      _new = Int32List(diff.lineCount)..fillRange(0, diff.lineCount, -1);

  /// The diff whose lines are counted.
  final UnifiedDiff diff;

  final Int32List _old;

  /// Is -1 where neither file has been counted yet.
  final Int32List _new;

  /// How many lines have been counted.
  var counted = 0;

  /// The depth immediately before [line], read with [builder].
  int before(GlazeSpanBuilder builder, int line) {
    if (_new[line] < 0) {
      _countTo(builder, line);
    }
    return diff.kindOf(line) == DiffLineKind.removed ? _old[line] : _new[line];
  }

  void _countTo(GlazeSpanBuilder builder, int line) {
    var at = line;
    while (at > 0 && _new[at] < 0 && !_startsAnew(at)) {
      at--;
    }
    if (_new[at] < 0) {
      _new[at] = 0;
      counted++;
    }
    var oldDepth = _old[at];
    var newDepth = _new[at];
    final lines = diff.highlighted;
    for (; at < line; at++) {
      switch (diff.kindOf(at)) {
        case DiffLineKind.header || DiffLineKind.hunk || DiffLineKind.meta:
          break;
        case DiffLineKind.removed:
          oldDepth = builder.advanceHighlightedBracketDepth(
            lines,
            at,
            oldDepth,
          );
        case DiffLineKind.added:
          newDepth = builder.advanceHighlightedBracketDepth(
            lines,
            at,
            newDepth,
          );
        case DiffLineKind.context:
          final same = oldDepth == newDepth;
          newDepth = builder.advanceHighlightedBracketDepth(
            lines,
            at,
            newDepth,
          );
          oldDepth = same
              ? newDepth
              : builder.advanceHighlightedBracketDepth(lines, at, oldDepth);
      }
      _old[at + 1] = oldDepth;
      _new[at + 1] = newDepth;
      counted++;
    }
  }

  bool _startsAnew(int line) => switch (diff.kindOf(line)) {
    DiffLineKind.header || DiffLineKind.hunk => true,
    _ => false,
  };
}
