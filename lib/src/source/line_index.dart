/// Single-pass line-start indexers shared by document and snapshot builders.
library;

import 'dart:typed_data';

final _emptyStarts = Int32List(0);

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
  for (var i = 0; i < length; i++) {
    if (text.codeUnitAt(i) == 0x0A) {
      if (n + 1 >= buf.length) {
        buf = Int32List(buf.length * 2)..setRange(0, n, buf);
      }
      buf[n++] = i + 1;
    }
  }
  buf[n] = length + 1;
  final used = n + 1;
  if (used >= (buf.length * 3) >> 2) {
    return Int32List.sublistView(buf, 0, used);
  }
  return Int32List(used)..setRange(0, used, buf);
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
  var cap = (length >>> 4) + 16;
  if (cap < 16) {
    cap = 16;
  }
  var buf = Int32List(cap);
  var n = 1;
  var or = 0;
  for (var i = 0; i < length; i++) {
    final b = bytes[i];
    or |= b;
    if (abortOnNonAscii && b >= 0x80) {
      return (_emptyStarts, false);
    }
    if (b == 0x0A) {
      if (n + 1 >= buf.length) {
        buf = Int32List(buf.length * 2)..setRange(0, n, buf);
      }
      buf[n++] = i + 1;
    }
  }
  buf[n] = length + 1;
  final used = n + 1;
  final starts = used >= (buf.length * 3) >> 2
      ? Int32List.sublistView(buf, 0, used)
      : (Int32List(used)..setRange(0, used, buf));
  return (starts, or < 0x80);
}
