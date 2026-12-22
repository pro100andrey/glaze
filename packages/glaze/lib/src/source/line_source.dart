/// Line-oriented source interface consumed by the highlighter: [LineSource].
library;

import '../kernel/scanner.dart';

/// Lines of source text indexed from `0`, each without its trailing line break.
///
/// Offsets within a line are always UTF-16 code units matching [line].
abstract interface class LineSource {
  /// Number of lines in this source, always at least `1`.
  ///
  /// Text ending in a line break ends with an empty trailing line.
  int get lineCount;

  /// Returns line [index] without its line break, keeping it in the source's
  /// warm cache when supported.
  String line(int index);

  /// Returns line [index] without disturbing the source's warm line cache.
  String readLine(int index);

  /// Length of line [index] in UTF-16 code units.
  int lineLength(int index);

  /// Returns the UTF-16 code unit at [offset] on line [index].
  int codeUnitAt(int index, int offset);

  /// Whether every code unit on line [index] is pure ASCII (`< 0x80`).
  bool isAsciiLine(int index);

  /// Binds line [index] directly into [scanner] without allocating a [String]
  /// when the backing storage supports zero-copy slicing.
  void feedScanner(TokenScanner scanner, int index, {bool first = false});
}
