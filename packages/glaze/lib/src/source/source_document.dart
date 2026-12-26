/// Immutable indexed source text backed by a [String] or UTF-8 [Uint8List]:
/// [SourceDocument].
library;

import 'dart:convert';
import 'dart:typed_data';

import '../kernel/scanner.dart';
import 'clock_cache.dart';
import 'line_index.dart';
import 'line_source.dart';

/// Immutable source text indexed by line start offsets in one [Int32List].
///
/// Materialized line strings are cached in a fixed-size [ClockLineCache] so
/// repeated reads perform zero map mutations or allocations. When feeding a
/// [TokenScanner], string documents and ASCII lines of UTF-8 documents scan
/// directly in place with zero string allocations.
final class SourceDocument implements LineSource {
  /// Indexes [text] with a [ClockLineCache] of [cacheLines] entries.
  factory SourceDocument.fromString(
    String text, {
    int cacheLines = defaultCacheLines,
  }) {
    final starts = indexStringLines(text);
    return SourceDocument._string(text, starts, cacheLines);
  }

  SourceDocument._string(
    String text,
    this._starts,
    this.cacheLines,
  ) : _text = text,
      _bytes = null,
      _ascii = false,
      _cache = ClockLineCache(_capCache(cacheLines, _starts.length - 1));

  /// Indexes UTF-8 [bytes] without copying them (invalid sequences decode to
  /// U+FFFD).
  factory SourceDocument.fromUtf8(
    Uint8List bytes, {
    int cacheLines = defaultCacheLines,
  }) {
    final (starts, ascii) = indexUtf8Lines(bytes);
    return SourceDocument._utf8(bytes, starts, ascii, cacheLines);
  }

  SourceDocument._utf8(
    Uint8List bytes,
    this._starts,
    this._ascii,
    this.cacheLines,
  ) : _text = null,
      _bytes = bytes,
      _cache = ClockLineCache(_capCache(cacheLines, _starts.length - 1));

  static int _capCache(int requested, int lineCount) {
    final minLines = lineCount < 1 ? 1 : lineCount;
    return requested < minLines ? requested : minLines;
  }

  /// Default number of materialized line strings held in the Clock cache.
  static const defaultCacheLines = 1024;

  /// Requested capacity of the line string cache.
  final int cacheLines;

  final String? _text;
  final Uint8List? _bytes;
  final bool _ascii;
  final ClockLineCache _cache;

  final Int32List _starts;
  var _made = 0;

  /// Whether this document is backed by a Dart [String].
  bool get hasText => _text != null;

  /// Inclusive start offset of line [index] in the backing string or bytes.
  int lineStart(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    return _starts[index];
  }

  /// Exclusive end offset of line [index] before its `\n` or `\r\n`.
  int lineEnd(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    return _end(index);
  }

  /// Size of the line-start index in bytes.
  int get indexBytes => _starts.lengthInBytes;

  /// Number of line strings materialized so far.
  int get linesMade => _made;

  /// Whether every unit in this document is pure ASCII (`< 0x80`).
  bool get isAscii => _bytes == null ? _stringIsAscii : _ascii;

  late final bool _stringIsAscii = _checkAscii();

  bool _checkAscii() {
    final text = _text!;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) >= 0x80) {
        return false;
      }
    }
    return true;
  }

  @override
  int get lineCount => _starts.length - 1;

  int _end(int index) {
    final end = _starts[index + 1] - 1;
    if (end > _starts[index]) {
      final before = _bytes == null
          ? _text!.codeUnitAt(end - 1)
          : _bytes[end - 1];
      if (before == 0x0D) {
        return end - 1;
      }
    }
    return end;
  }

  /// Offset on line [index] of the first code unit at or after [from] whose
  /// entry in [table] is not zero, or `-1`.
  ///
  /// Units past the end of [table] never match, so a 128-entry table looks for
  /// ASCII characters. Reads the backing store in one loop, which is much
  /// faster than calling [codeUnitAt] for every unit.
  int indexOfAny(int index, Uint8List table, [int from = 0]) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final start = _starts[index];
    final end = _end(index);
    RangeError.checkValueInInterval(from, 0, end - start, 'from');
    final text = _text;
    final int at;
    if (text != null) {
      at = indexInString(text, table, start + from, end);
    } else if (_ascii || _bytesLineIsAscii(_bytes!, start, end)) {
      at = indexInBytes(_bytes!, table, start + from, end);
    } else {
      final decoded = readLine(index);
      return indexInString(decoded, table, from, decoded.length);
    }
    return at < 0 ? -1 : at - start;
  }

  /// Whether line [index] contains only ASCII code units (`< 0x80`).
  @override
  bool isAsciiLine(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final bytes = _bytes;
    if (bytes == null) {
      return _stringLineIsAscii(index);
    }
    if (_ascii) {
      return true;
    }
    for (var i = _starts[index], e = _end(index); i < e; i++) {
      if (bytes[i] >= 0x80) {
        return false;
      }
    }
    return true;
  }

  bool _stringLineIsAscii(int index) {
    final text = _text!;
    for (var i = _starts[index], e = _end(index); i < e; i++) {
      if (text.codeUnitAt(i) >= 0x80) {
        return false;
      }
    }
    return true;
  }

  @override
  void feedScanner(TokenScanner scanner, int index, {bool first = false}) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final text = _text;
    if (text != null) {
      scanner.resetRangeTrusted(
        text,
        _starts[index],
        _end(index),
        first: first,
      );
      return;
    }
    final bytes = _bytes!;
    final start = _starts[index];
    final end = _end(index);
    if (_ascii || _bytesLineIsAscii(bytes, start, end)) {
      scanner.resetAsciiBytesTrusted(bytes, start, end, first: first);
      return;
    }
    scanner.reset(
      scanner.skipTokens ? readLine(index) : line(index),
      first: first,
    );
  }

  static bool _bytesLineIsAscii(Uint8List bytes, int start, int end) {
    var or = 0;
    for (var i = start; i < end; i++) {
      or |= bytes[i];
    }
    return or < 0x80;
  }

  @override
  String line(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final kept = _cache.get(index);
    if (kept != null) {
      return kept;
    }
    final made = _make(index);
    _cache.put(index, made);
    return made;
  }

  @override
  String readLine(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    return _cache.peek(index) ?? _make(index);
  }

  String _make(int index) {
    final start = _starts[index];
    final end = _end(index);
    final bytes = _bytes;
    final String made;
    if (bytes == null) {
      made = _text!.substring(start, end);
    } else if (_ascii) {
      made = String.fromCharCodes(bytes, start, end);
    } else {
      made = utf8.decode(
        Uint8List.sublistView(bytes, start, end),
        allowMalformed: true,
      );
    }
    _made++;
    return made;
  }

  @override
  int lineLength(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    if (_bytes == null || _ascii || isAsciiLine(index)) {
      return _end(index) - _starts[index];
    }
    return line(index).length;
  }

  /// Returns the UTF-16 code unit at [offset] on line [index].
  @override
  int codeUnitAt(int index, int offset) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final bytes = _bytes;
    if (bytes == null || _ascii) {
      final at = _starts[index] + offset;
      if (offset < 0 || at >= _end(index)) {
        throw RangeError.range(offset, 0, _end(index) - _starts[index] - 1);
      }
      return _unit(at);
    }
    if (isAsciiLine(index)) {
      RangeError.checkValueInInterval(
        offset,
        0,
        _end(index) - _starts[index] - 1,
        'offset',
      );
      return bytes[_starts[index] + offset];
    }
    return line(index).codeUnitAt(offset);
  }

  /// Zero-copy view of line [index]'s bytes when backed by UTF-8 and pure
  /// ASCII; `null` otherwise.
  Uint8List? asciiBytes(int index) {
    final bytes = _bytes;
    if (bytes == null || !(_ascii || isAsciiLine(index))) {
      return null;
    }
    return Uint8List.sublistView(bytes, _starts[index], _end(index));
  }

  /// Column width of line [index] when it consists solely of printable ASCII
  /// and tabs, or `null` if it contains any other unit.
  int? plainColumns(int index, int tabWidth) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final bytes = _bytes;
    final text = _text;
    var column = 0;
    for (var i = _starts[index], e = _end(index); i < e; i++) {
      final c = bytes == null ? text!.codeUnitAt(i) : bytes[i];
      if (c == 0x09) {
        column += tabWidth - column % tabWidth;
      } else if (c < 0x20 || c >= 0x7F) {
        return null;
      } else {
        column++;
      }
    }
    return column;
  }

  /// JS-safe 30-bit hash of the UTF-16 code units of line [index].
  int lineHash(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    var h = 0;
    final bytes = _bytes;
    if (bytes != null && (_ascii || isAsciiLine(index))) {
      for (var i = _starts[index], e = _end(index); i < e; i++) {
        h = (h * 31 + bytes[i]) & 0x3FFFFFFF;
      }
    } else if (bytes == null) {
      final text = _text!;
      for (var i = _starts[index], e = _end(index); i < e; i++) {
        h = (h * 31 + text.codeUnitAt(i)) & 0x3FFFFFFF;
      }
    } else {
      final text = line(index);
      for (var i = 0; i < text.length; i++) {
        h = (h * 31 + text.codeUnitAt(i)) & 0x3FFFFFFF;
      }
    }
    return h;
  }

  /// Whether line [index] equals line [otherIndex] of [other], avoiding
  /// string allocation when both lines are ASCII or string-backed.
  bool lineEquals(int index, SourceDocument other, int otherIndex) {
    final length = lineLength(index);
    if (length != other.lineLength(otherIndex)) {
      return false;
    }
    if (_bytes != null && !(_ascii || isAsciiLine(index)) ||
        other._bytes != null &&
            !(other._ascii || other.isAsciiLine(otherIndex))) {
      return line(index) == other.line(otherIndex);
    }
    final a = _starts[index];
    final b = other._starts[otherIndex];
    for (var i = 0; i < length; i++) {
      if (_unit(a + i) != other._unit(b + i)) {
        return false;
      }
    }
    return true;
  }

  int _unit(int at) => _bytes == null ? _text!.codeUnitAt(at) : _bytes[at];

  /// Returns lines `[first, end)` with their original line breaks intact.
  String slice(int first, int end) {
    RangeError.checkValidRange(first, end, lineCount);
    if (first == end) {
      return '';
    }
    final from = _starts[first];
    final to = _end(end - 1);
    final bytes = _bytes;
    if (bytes == null) {
      return _text!.substring(from, to);
    }
    final view = Uint8List.sublistView(bytes, from, to);
    return _ascii
        ? String.fromCharCodes(view)
        : utf8.decode(view, allowMalformed: true);
  }

  /// Full document text as a [String].
  String get text =>
      _bytes == null ? _text! : utf8.decode(_bytes, allowMalformed: true);

  @override
  String toString() => 'SourceDocument($lineCount lines)';
}
