/// The token a code view reports when it is tapped.
library;

import 'package:flutter/foundation.dart';
import 'package:glaze/glaze.dart';

/// One highlighted token of one line, as handed to `onTokenTap`.
@immutable
final class GlazeToken {
  /// Creates a token covering columns [start] to [end] of [line].
  const GlazeToken({
    required this.line,
    required this.start,
    required this.end,
    required this.kind,
    required this.text,
  });

  /// Zero-based line index.
  final int line;

  /// First column of the token, in UTF-16 code units.
  final int start;

  /// Column after the last one of the token, in UTF-16 code units.
  final int end;

  /// What the highlighter took the token for.
  final TokenKind kind;

  /// The characters of the token.
  ///
  /// A token that spans several lines is reported one line at a time.
  final String text;

  @override
  bool operator ==(Object other) =>
      other is GlazeToken &&
      other.line == line &&
      other.start == start &&
      other.end == end &&
      other.kind == kind &&
      other.text == text;

  @override
  int get hashCode => Object.hash(line, start, end, kind, text);

  @override
  String toString() => 'GlazeToken($line:$start-$end, ${kind.name}, "$text")';
}
