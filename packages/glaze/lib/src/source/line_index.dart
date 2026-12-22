/// Single-pass line-start indexers shared by document and snapshot builders.
library;

import 'dart:typed_data';

final _emptyStarts = Int32List(0);
final _noWords = Uint32List(0);

/// Computes line-start offsets for [text] with a trailing sentinel
/// `text.length + 1`.
Int32List indexStringLines(String text) {
  final length = text.length;
  RangeError.checkValueInInterval(length, 0, 0x7FFFFFFE, 'length');
  var cap = (length >>> 4) + 16;
  if (cap < 16) {
    cap = 16;
  }
  var buf = Int32List(cap);
  var n = 1;
  for (
    var at = _nextLineFeed(text, 0, length);
    at < length;
    at = _nextLineFeed(text, at + 1, length)
  ) {
    if (n + 1 >= buf.length) {
      buf = Int32List(buf.length * 2)..setRange(0, n, buf);
    }
    buf[n++] = at + 1;
  }
  buf[n] = length + 1;
  final used = n + 1;
  if (used >= (buf.length * 3) >> 2) {
    return Int32List.sublistView(buf, 0, used);
  }
  return Int32List(used)..setRange(0, used, buf);
}

/// Offset of the first line feed of [text] in `[from, end)`, or [end].
///
/// Kept out of the caller: a loop that also grows a buffer spills every
/// register on each step and runs several times slower.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-bounds-checks')
int _nextLineFeed(String text, int from, int end) {
  var i = from;
  while (i < end && text.codeUnitAt(i) != 0x0A) {
    i++;
  }
  return i;
}

/// Computes line-start offsets and checks pure ASCII for UTF-8 [bytes] in a
/// single pass.
///
/// When [abortOnNonAscii] is `true`, returns `(empty, false)` immediately on
/// the first byte `>= 0x80`.
(Int32List, bool) indexUtf8Lines(
  Uint8List bytes, {
  bool abortOnNonAscii = false,
}) {
  final length = bytes.length;
  RangeError.checkValueInInterval(length, 0, 0x7FFFFFFE, 'length');
  // Four bytes at a time from the first aligned offset. The unaligned head and
  // the tail are looked at byte by byte.
  final head = -bytes.offsetInBytes & 3;
  final words = length < head + 4
      ? _noWords
      : Uint32List.sublistView(bytes, head, head + ((length - head) & ~3));
  final tail = words.isEmpty ? 0 : head + words.length * 4;
  final index = _Utf8Index(bytes, (length >>> 4) + 16);
  if (tail > 0) {
    index.addRange(0, head);
  }
  for (
    var w = _nextNotableWord(words, 0);
    w < words.length;
    w = _nextNotableWord(words, w + 1)
  ) {
    index.addRange(head + w * 4, head + w * 4 + 4);
    if (abortOnNonAscii && !index.isAscii) {
      return (_emptyStarts, false);
    }
  }
  index.addRange(tail, length);
  if (abortOnNonAscii && !index.isAscii) {
    return (_emptyStarts, false);
  }
  return (index.finish(), index.isAscii);
}

/// Index of the first word of [words] from [from] on that holds a line feed or
/// a byte `>= 0x80`, or the length of [words].
///
/// Subtracting one from each byte borrows only out of a zero byte, which a line
/// feed becomes after the exclusive or.
@pragma('vm:never-inline')
int _nextNotableWord(Uint32List words, int from) {
  final length = words.length;
  var i = from;
  while (i < length) {
    final word = words[i];
    if (((((word ^ 0x0A0A0A0A) - 0x01010101) | word) & 0x80808080) != 0) {
      break;
    }
    i++;
  }
  return i;
}

final class _Utf8Index {
  _Utf8Index(this._bytes, int capacity) : _starts = Int32List(capacity);

  final Uint8List _bytes;
  Int32List _starts;
  var _count = 1;

  /// Whether every byte added so far is below `0x80`.
  var isAscii = true;

  void addRange(int from, int to) {
    for (var i = from; i < to; i++) {
      final byte = _bytes[i];
      if (byte == 0x0A) {
        if (_count + 1 >= _starts.length) {
          _starts = Int32List(_starts.length * 2)..setRange(0, _count, _starts);
        }
        _starts[_count++] = i + 1;
      } else if (byte >= 0x80) {
        isAscii = false;
      }
    }
  }

  Int32List finish() {
    final used = _count + 1;
    _starts[_count] = _bytes.length + 1;
    return used >= (_starts.length * 3) >> 2
        ? Int32List.sublistView(_starts, 0, used)
        : (Int32List(used)..setRange(0, used, _starts));
  }
}

/// Offset in `[from, to)` of the first unit of [text] whose entry in [table] is
/// not zero, or `-1`.
///
/// Units past the end of [table] never match.
int indexInString(String text, Uint8List table, int from, int to) {
  RangeError.checkValidRange(from, to, text.length);
  return _indexInString(text, table, from, to);
}

@pragma('vm:unsafe:no-bounds-checks')
int _indexInString(String text, Uint8List table, int from, int to) {
  final units = table.length;
  for (var i = from; i < to; i++) {
    final unit = text.codeUnitAt(i);
    if (unit < units && table[unit] != 0) {
      return i;
    }
  }
  return -1;
}

/// Offset in `[from, to)` of the first of [bytes] whose entry in [table] is not
/// zero, or `-1`.
int indexInBytes(Uint8List bytes, Uint8List table, int from, int to) {
  RangeError.checkValidRange(from, to, bytes.length);
  return _indexInBytes(bytes, table, from, to);
}

@pragma('vm:unsafe:no-bounds-checks')
int _indexInBytes(Uint8List bytes, Uint8List table, int from, int to) {
  final units = table.length;
  for (var i = from; i < to; i++) {
    final unit = bytes[i];
    if (unit < units && table[unit] != 0) {
      return i;
    }
  }
  return -1;
}

/// Offset in `[from, to)` of the first of [units] whose entry in [table] is not
/// zero, or `-1`.
int indexInUnits(Uint16List units, Uint8List table, int from, int to) {
  RangeError.checkValidRange(from, to, units.length);
  return _indexInUnits(units, table, from, to);
}

@pragma('vm:unsafe:no-bounds-checks')
int _indexInUnits(Uint16List units, Uint8List table, int from, int to) {
  final known = table.length;
  for (var i = from; i < to; i++) {
    final unit = units[i];
    if (unit < known && table[unit] != 0) {
      return i;
    }
  }
  return -1;
}
