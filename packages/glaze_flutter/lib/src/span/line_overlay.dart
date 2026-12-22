/// Priority-ordered line overlay intervals merged on top of syntax tokens.
library;

import 'package:flutter/widgets.dart';

/// Standard layer priorities used when merging [GlazeLineOverlay] intervals.
abstract final class GlazeOverlayPriority {
  /// Subtle background tint across a line range.
  static const lineTint = 10;

  /// Intraline word-diff highlight.
  static const diffWord = 20;

  /// Non-active search match highlight.
  static const searchMatch = 30;

  /// Active/current search match highlight.
  static const activeSearchMatch = 40;

  /// Compiler or linter diagnostic underline.
  static const diagnostic = 50;

  /// Matching or unmatched bracket pair highlight.
  static const matchingBracket = 60;
}

/// A styled range `[start, end)` on a single line merged in ascending
/// [priority] order over syntax token styles.
final class GlazeLineOverlay {
  /// Creates an overlay spanning UTF-16 offsets `[start, end)`.
  const GlazeLineOverlay({
    required this.start,
    required this.end,
    required this.style,
    this.priority = GlazeOverlayPriority.searchMatch,
  });

  /// Inclusive UTF-16 start offset on the line.
  final int start;

  /// Exclusive UTF-16 end offset on the line.
  final int end;

  /// Style merged onto underlying token styles.
  final TextStyle style;

  /// Layer order (lower values merge first, higher values take precedence).
  final int priority;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GlazeLineOverlay &&
          other.start == start &&
          other.end == end &&
          other.style == style &&
          other.priority == priority;

  @override
  int get hashCode => Object.hash(start, end, style, priority);
}
