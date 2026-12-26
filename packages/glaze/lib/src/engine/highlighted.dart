/// Flat 3-array batch syntax highlighting snapshot: [Highlighted].
library;

import 'dart:convert';
import 'dart:typed_data';

import '../kernel/language.dart';
import '../kernel/registry.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../source/line_index.dart';

/// Immutable, isolate-transferable syntax highlighting result stored in three
/// flat typed arrays: line start offsets, per-line token offsets, and packed
/// token words.
///
/// Trailing [TokenKind.plain] text on each line is implicit and takes zero
/// storage. Pure-ASCII UTF-8 inputs retain only the original [Uint8List] and
/// materialize a [String] lazily if [source] or [lineText] is read.
final class Highlighted {
  Highlighted._({
    required this._text,
    required this._bytes,
    required this._lineStarts,
    required this._lineOffsets,
    required this._tokens,
  });

  String? _text;
  final Uint8List? _bytes;
  final Int32List _lineStarts;
  final Int32List _lineOffsets;
  final Uint32List _tokens;

  /// Full highlighted text as a [String].
  ///
  /// For pure-ASCII UTF-8 inputs this decodes the retained byte buffer on first
  /// access.
  String get source => _text ??= String.fromCharCodes(_bytes!);

  /// Whether this snapshot is backed directly by a pure-ASCII [Uint8List]
  /// without having materialized a [String].
  bool get isAsciiBytesBacked => _bytes != null && _text == null;

  /// Total number of lines (at least `1`).
  int get lineCount => _lineStarts.length - 1;

  /// Total number of explicit non-trailing-plain packed token words across the
  /// entire snapshot.
  int get runCount => _tokens.length;

  /// Inclusive start offset of [line] in the source text or byte buffer.
  int lineStart(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    return _lineStarts[line];
  }

  /// Exclusive end offset of [line] before its `\n` or `\r\n`.
  int lineEnd(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    return _end(line);
  }

  /// Length of [line] in UTF-16 code units (excluding its line break),
  /// computed in O(1) without allocating a [String].
  int lineLength(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    return _end(line) - _lineStarts[line];
  }

  /// Offset on line [line] of the first code unit at or after [from] whose
  /// entry in [table] is not zero, or `-1`.
  ///
  /// Units past the end of [table] never match, so a 128-entry table looks for
  /// ASCII characters. Reads the backing store in one loop, which is much
  /// faster than calling [codeUnitAt] for every unit.
  int indexOfAny(int line, Uint8List table, [int from = 0]) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    final start = _lineStarts[line];
    final end = _end(line);
    RangeError.checkValueInInterval(from, 0, end - start, 'from');
    final text = _text;
    final at = text != null
        ? indexInString(text, table, start + from, end)
        : indexInBytes(_bytes!, table, start + from, end);
    return at < 0 ? -1 : at - start;
  }

  /// Returns the UTF-16 code unit at [offset] on [line] without materializing
  /// a [String] (preserving [isAsciiBytesBacked]).
  int codeUnitAt(int line, int offset) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    final start = _lineStarts[line];
    final len = _end(line) - start;
    RangeError.checkValidIndex(offset, this, 'offset', len);
    return _unit(start + offset);
  }

  /// Whether every code unit on [line] is pure ASCII (`< 0x80`).
  bool isAsciiLine(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    if (_bytes != null) {
      return true;
    }
    final text = _text!;
    for (var i = _lineStarts[line], e = _end(line); i < e; i++) {
      if (text.codeUnitAt(i) >= 0x80) {
        return false;
      }
    }
    return true;
  }

  int _end(int line) {
    final end = _lineStarts[line + 1] - 1;
    if (end > _lineStarts[line] && _unit(end - 1) == 0x0D) {
      return end - 1;
    }
    return end;
  }

  @pragma('vm:prefer-inline')
  int _unit(int at) => _bytes == null ? _text!.codeUnitAt(at) : _bytes[at];

  /// Returns the text of [line] without its line break.
  String lineText(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    final start = _lineStarts[line];
    final end = _end(line);
    final text = _text;
    if (text != null) {
      return text.substring(start, end);
    }
    return String.fromCharCodes(_bytes!, start, end);
  }

  /// Zero-copy [LineTokens] view over the packed tokens of [line].
  LineTokens lineTokens(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    final start = _lineOffsets[line];
    final end = _lineOffsets[line + 1];
    if (start == end) {
      return LineTokens.empty;
    }
    return LineTokens(_tokens, start, end - start);
  }

  /// Visits each token run on [line] in ascending order.
  ///
  /// When [includePlain] is `false` (the default), [TokenKind.plain] spans are
  /// skipped.
  void forEachRun(
    int line,
    void Function(int start, int end, TokenKind kind) fn, {
    bool includePlain = false,
  }) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    final start = _lineOffsets[line];
    final end = _lineOffsets[line + 1];
    final lineLength = _end(line) - _lineStarts[line];
    var pos = 0;
    for (var i = start; i < end; i++) {
      final word = _tokens[i];
      final runEnd = word >>> 8;
      final kindIndex = word & 0xFF;
      if (kindIndex != 0 || includePlain) {
        fn(pos, runEnd, TokenKind.values[kindIndex]);
      }
      pos = runEnd;
    }
    if (includePlain && pos < lineLength) {
      fn(pos, lineLength, TokenKind.plain);
    }
  }

  /// Visits token runs on [line] clipped to `[startCol, endCol)` with a
  /// zero-closure [visit] callback and O(log K) binary search for [startCol].
  void visitLineRuns<S>(
    int line,
    S state,
    LineRunVisitor<S> visit, {
    int startCol = 0,
    int? endCol,
    bool includePlain = false,
  }) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    final start = _lineOffsets[line];
    final end = _lineOffsets[line + 1];
    final lineLength = _end(line) - _lineStarts[line];
    final from = startCol < 0 ? 0 : startCol;
    final hasEnd = endCol != null;
    final limit = hasEnd && endCol < lineLength ? endCol : lineLength;
    if (hasEnd && limit <= from) {
      return;
    }
    var low = start;
    if (from > 0) {
      var high = end;
      while (low < high) {
        final mid = (low + high) >>> 1;
        if ((_tokens[mid] >>> 8) > from) {
          high = mid;
        } else {
          low = mid + 1;
        }
      }
    }
    var pos = low == start ? 0 : (_tokens[low - 1] >>> 8);
    for (var i = low; i < end; i++) {
      final word = _tokens[i];
      final runEnd = word >>> 8;
      if (hasEnd && pos >= limit) {
        return;
      }
      final kindIndex = word & 0xFF;
      if (kindIndex != 0 || includePlain) {
        final s = pos < from ? from : pos;
        final e = hasEnd && runEnd > limit ? limit : runEnd;
        if (e > s) {
          visit(state, s, e, TokenKind.values[kindIndex]);
        }
      }
      pos = runEnd;
    }
    if (includePlain) {
      final tailStart = pos < from ? from : pos;
      if (tailStart < limit) {
        visit(state, tailStart, limit, TokenKind.plain);
      }
    }
  }

  /// Returns the token runs on [line] as a list of records.
  ///
  /// When [includePlain] is `false` (the default), [TokenKind.plain] spans are
  /// skipped.
  List<TokenRun> runsOf(int line, {bool includePlain = false}) {
    final runs = <TokenRun>[];
    forEachRun(
      line,
      (start, end, kind) => runs.add((start: start, end: end, kind: kind)),
      includePlain: includePlain,
    );
    return runs;
  }

  /// Compares [line] of this snapshot with [otherLine] of [other] without
  /// allocating substrings.
  bool lineEquals(int line, Highlighted other, int otherLine) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    RangeError.checkValidIndex(otherLine, other, 'otherLine', other.lineCount);
    final aStart = _lineStarts[line];
    final aLen = _end(line) - aStart;
    final bStart = other._lineStarts[otherLine];
    final bLen = other._end(otherLine) - bStart;
    if (aLen != bLen) {
      return false;
    }
    for (var i = 0; i < aLen; i++) {
      if (_unit(aStart + i) != other._unit(bStart + i)) {
        return false;
      }
    }
    return true;
  }

  @override
  String toString() => 'Highlighted($lineCount lines, $runCount runs)';
}

/// For renderers in this package: a string that holds lines [startLine] up to
/// but not including [endLine] of [highlighted], the offset in the source at
/// which that string begins, and whether the source ends in a CR with no line
/// feed, which [Highlighted.lineEnd] leaves out. The range is not empty.
///
/// For a snapshot of ASCII bytes only the lines asked for are decoded, and the
/// snapshot does not keep the string.
(String, int, bool) textOfLines(
  Highlighted highlighted,
  int startLine,
  int endLine,
) {
  final starts = highlighted._lineStarts;
  final start = starts[startLine];
  final end = starts[endLine] - 1;
  final endsInCr =
      endLine == highlighted.lineCount &&
      end > starts[endLine - 1] &&
      highlighted._unit(end - 1) == 0x0D;
  final text = highlighted._text;
  if (text != null) {
    return (text, 0, endsInCr);
  }
  return (
    String.fromCharCodes(highlighted._bytes!, start, end),
    start,
    endsInCr,
  );
}

/// Internal builder constructing a [Highlighted] snapshot from pre-lexed flat
/// typed arrays (used by `package:glaze/diff.dart`).
Highlighted makeHighlighted(
  String text,
  Int32List lineStarts,
  Int32List lineOffsets,
  Uint32List tokens,
) => Highlighted._(
  text: text,
  bytes: null,
  lineStarts: lineStarts,
  lineOffsets: lineOffsets,
  tokens: tokens,
);

/// Lexes [source] in [language] into a flat 3-array [Highlighted] snapshot
/// without allocating per-line substrings.
Highlighted buildHighlighted(
  Language language,
  String source, {
  LanguageRegistry? registry,
}) {
  final lineStarts = indexStringLines(source);
  final lineCount = lineStarts.length - 1;
  final lineOffsets = Int32List(lineCount + 1);
  final states = StateTable();
  final scanner = TokenScanner('', states, registry);
  final lexer = language.lexer;
  var capacity = lineCount * 9;
  if (capacity < 64) {
    capacity = 64;
  }
  var tokens = Uint32List(capacity);
  var total = 0;
  var state = StateId.root;
  final roots = [0];

  for (var line = 0; line < lineCount; line++) {
    lineOffsets[line] = total;
    final start = lineStarts[line];
    var end = lineStarts[line + 1] - 1;
    if (end > start && source.codeUnitAt(end - 1) == 0x0D) {
      end--;
    }
    scanner.resetRangeTrusted(source, start, end, first: line == 0);
    if (tokens.length - total >= 64) {
      scanner.bindArena(tokens, total);
    }
    state = lexer.lexLine(scanner, state);
    final count = scanner.packedCount;
    if (scanner.isInBoundArena) {
      total += count;
    } else {
      if (total + count > tokens.length) {
        var nextSize = tokens.length * 2;
        while (nextSize < total + count) {
          nextSize *= 2;
        }
        tokens = Uint32List(nextSize)..setRange(0, total, tokens);
      }
      if (count > 0) {
        scanner.copyPackedInto(tokens, total);
        total += count;
      }
    }
    if (states.wantsCollect) {
      roots[0] = state.id;
      states.collect(roots);
      state = StateId(roots[0]);
    }
  }
  scanner.unbindArena();
  lineOffsets[lineCount] = total;
  final trimmed = total == 0
      ? Uint32List(0)
      : total >= (tokens.length >> 1)
      ? Uint32List.sublistView(tokens, 0, total)
      : (Uint32List(total)..setRange(0, total, tokens));
  return Highlighted._(
    text: source,
    bytes: null,
    lineStarts: lineStarts,
    lineOffsets: lineOffsets,
    tokens: trimmed,
  );
}

/// Lexes UTF-8 [bytes] in [language] into a flat 3-array [Highlighted]
/// snapshot.
///
/// Pure-ASCII inputs are lexed directly on [bytes] with zero [String]
/// allocations. Mixed UTF-8 inputs are decoded once with malformed sequences
/// replaced by U+FFFD.
Highlighted buildHighlightedUtf8(
  Language language,
  Uint8List bytes, {
  LanguageRegistry? registry,
}) {
  final (lineStarts, isAscii) = indexUtf8Lines(bytes, abortOnNonAscii: true);
  if (!isAscii) {
    return buildHighlighted(
      language,
      utf8.decode(bytes, allowMalformed: true),
      registry: registry,
    );
  }
  final lineCount = lineStarts.length - 1;
  final lineOffsets = Int32List(lineCount + 1);
  final states = StateTable();
  final scanner = TokenScanner('', states, registry);
  final lexer = language.lexer;
  var capacity = lineCount * 9;
  if (capacity < 64) {
    capacity = 64;
  }
  var tokens = Uint32List(capacity);
  var total = 0;
  var state = StateId.root;
  final roots = [0];

  for (var line = 0; line < lineCount; line++) {
    lineOffsets[line] = total;
    final start = lineStarts[line];
    var end = lineStarts[line + 1] - 1;
    if (end > start && bytes[end - 1] == 0x0D) {
      end--;
    }
    scanner.resetAsciiBytesTrusted(bytes, start, end, first: line == 0);
    if (tokens.length - total >= 64) {
      scanner.bindArena(tokens, total);
    }
    state = lexer.lexLine(scanner, state);
    final count = scanner.packedCount;
    if (scanner.isInBoundArena) {
      total += count;
    } else {
      if (total + count > tokens.length) {
        var nextSize = tokens.length * 2;
        while (nextSize < total + count) {
          nextSize *= 2;
        }
        tokens = Uint32List(nextSize)..setRange(0, total, tokens);
      }
      if (count > 0) {
        scanner.copyPackedInto(tokens, total);
        total += count;
      }
    }
    if (states.wantsCollect) {
      roots[0] = state.id;
      states.collect(roots);
      state = StateId(roots[0]);
    }
  }
  scanner.unbindArena();
  lineOffsets[lineCount] = total;
  final trimmed = total == 0
      ? Uint32List(0)
      : total >= (tokens.length >> 1)
      ? Uint32List.sublistView(tokens, 0, total)
      : (Uint32List(total)..setRange(0, total, tokens));
  return Highlighted._(
    text: null,
    bytes: bytes,
    lineStarts: lineStarts,
    lineOffsets: lineOffsets,
    tokens: trimmed,
  );
}
