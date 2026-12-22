/// Flat 3-array batch syntax highlighting snapshot: [Highlighted].
library;

import 'dart:convert';
import 'dart:typed_data';

import '../kernel/language.dart';
import '../kernel/registry.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';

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

/// Lexes [source] in [language] into a flat 3-array [Highlighted] snapshot
/// without allocating per-line substrings.
Highlighted buildHighlighted(
  Language language,
  String source, {
  LanguageRegistry? registry,
}) {
  final lineStarts = _indexString(source);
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
    state = lexer.lexLine(scanner, state);
    final count = scanner.packedCount;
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
    if (states.wantsCollect) {
      roots[0] = state.id;
      states.collect(roots);
      state = StateId(roots[0]);
    }
  }
  lineOffsets[lineCount] = total;
  final trimmed = total == 0
      ? Uint32List(0)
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
  if (!_isAscii(bytes)) {
    return buildHighlighted(
      language,
      utf8.decode(bytes, allowMalformed: true),
      registry: registry,
    );
  }
  final lineStarts = _indexBytes(bytes);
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
    state = lexer.lexLine(scanner, state);
    final count = scanner.packedCount;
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
    if (states.wantsCollect) {
      roots[0] = state.id;
      states.collect(roots);
      state = StateId(roots[0]);
    }
  }
  lineOffsets[lineCount] = total;
  final trimmed = total == 0
      ? Uint32List(0)
      : (Uint32List(total)..setRange(0, total, tokens));
  return Highlighted._(
    text: null,
    bytes: bytes,
    lineStarts: lineStarts,
    lineOffsets: lineOffsets,
    tokens: trimmed,
  );
}

bool _isAscii(Uint8List bytes) {
  final len = bytes.length;
  var or = 0;
  var i = 0;
  final limit = len - 3;
  while (i < limit) {
    or |= bytes[i] | bytes[i + 1] | bytes[i + 2] | bytes[i + 3];
    if (or >= 0x80) {
      return false;
    }
    i += 4;
  }
  while (i < len) {
    or |= bytes[i++];
  }
  return or < 0x80;
}

Int32List _indexString(String text) {
  final length = text.length;
  RangeError.checkValueInInterval(length, 0, 0x7FFFFFFE, 'length');
  var cap = (length >>> 4) + 16;
  if (cap < 16) {
    cap = 16;
  }
  var buf = Int32List(cap);
  var n = 1;
  for (var i = 0; i < length; i++) {
    if (text.codeUnitAt(i) == 0x0A) {
      if (n + 1 >= buf.length) {
        buf = Int32List(buf.length * 2)..setRange(0, n, buf);
      }
      buf[n++] = i + 1;
    }
  }
  buf[n] = length + 1;
  return Int32List(n + 1)..setRange(0, n + 1, buf);
}

Int32List _indexBytes(Uint8List bytes) {
  final length = bytes.length;
  RangeError.checkValueInInterval(length, 0, 0x7FFFFFFE, 'length');
  var cap = (length >>> 4) + 16;
  if (cap < 16) {
    cap = 16;
  }
  var buf = Int32List(cap);
  var n = 1;
  for (var i = 0; i < length; i++) {
    if (bytes[i] == 0x0A) {
      if (n + 1 >= buf.length) {
        buf = Int32List(buf.length * 2)..setRange(0, n, buf);
      }
      buf[n++] = i + 1;
    }
  }
  buf[n] = length + 1;
  return Int32List(n + 1)..setRange(0, n + 1, buf);
}
