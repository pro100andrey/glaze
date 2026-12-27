/// Rainbow bracket nesting depths of the lines of a diff.
library;

import 'dart:typed_data';

import 'package:glaze/diff.dart';

import '../span/span_builder.dart';

/// The bracket depth before each line of [diff].
///
/// A removed line is counted in the old file only and an added one in the new
/// file only: together they would count a changed line twice. A line of both
/// has the depth of the new file. Each hunk starts anew, as its colors do.
Int32List diffBracketDepths(UnifiedDiff diff, GlazeSpanBuilder builder) {
  final lines = diff.highlighted;
  final depths = Int32List(diff.lineCount);
  var before = 0;
  var after = 0;
  for (var line = 0; line < depths.length; line++) {
    switch (diff.kindOf(line)) {
      case DiffLineKind.header || DiffLineKind.hunk:
        before = 0;
        after = 0;
      case DiffLineKind.meta:
        break;
      case DiffLineKind.removed:
        depths[line] = before;
        before = builder.advanceHighlightedBracketDepth(lines, line, before);
      case DiffLineKind.added:
        depths[line] = after;
        after = builder.advanceHighlightedBracketDepth(lines, line, after);
      case DiffLineKind.context:
        depths[line] = after;
        final same = before == after;
        after = builder.advanceHighlightedBracketDepth(lines, line, after);
        before = same
            ? after
            : builder.advanceHighlightedBracketDepth(lines, line, before);
    }
  }
  return depths;
}
