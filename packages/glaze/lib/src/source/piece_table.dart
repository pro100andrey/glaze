/// Piece-table text buffer supporting zero-copy single-piece scanning:
/// [PieceTable].
library;

import 'dart:typed_data';

import '../kernel/scanner.dart';
import 'line_index.dart';

/// Text stored as ranges over an original immutable [String] and an append-only
/// typed [Uint16List] buffer of inserted code units, indexed by unboxed
/// parallel typed arrays with an incremental prefix-sum cache.
final class PieceTable {
  /// Creates a piece table initialized with [text].
  PieceTable(String text) : _original = text, length = text.length {
    if (text.isNotEmpty) {
      _pBuf[0] = 0;
      _pStart[0] = 0;
      _pLen[0] = text.length;
      _count = 1;
      _startsBuf[0] = 0;
      _startsValid = 1;
    }
  }

  /// Piece threshold triggering coalescing and occasional flattening.
  static const compactAt = 1024;

  String _original;
  var _added = Uint16List(256);
  var _addedLength = 0;

  var _pBuf = Uint8List(16);
  var _pStart = Int32List(16);
  var _pLen = Int32List(16);
  var _count = 0;

  var _startsBuf = Int32List(17);
  var _startsValid = 1;
  var _hint = 0;

  /// Total length of the document in UTF-16 code units.
  int length;

  /// Number of live pieces.
  int get pieceCount => _count;

  void _ensurePieceCap(int needed) {
    if (needed <= _pBuf.length) {
      return;
    }
    var size = _pBuf.length * 2;
    while (size < needed) {
      size *= 2;
    }
    _pBuf = Uint8List(size)..setRange(0, _count, _pBuf);
    _pStart = Int32List(size)..setRange(0, _count, _pStart);
    _pLen = Int32List(size)..setRange(0, _count, _pLen);
  }

  @pragma('vm:prefer-inline')
  void _invalidateFrom(int pieceIndex) {
    final limit = pieceIndex + 1;
    if (limit < _startsValid) {
      _startsValid = limit;
    }
  }

  Int32List get _starts {
    final count = _count;
    var buf = _startsBuf;
    if (count + 1 > buf.length) {
      var size = buf.length * 2;
      while (size < count + 1) {
        size *= 2;
      }
      final next = Int32List(size)..setRange(0, _startsValid, buf);
      buf = _startsBuf = next;
    }
    var valid = _startsValid;
    if (valid < 1) {
      buf[0] = 0;
      valid = 1;
    }
    if (valid <= count) {
      var at = buf[valid - 1];
      final lens = _pLen;
      for (var i = valid - 1; i < count; i++) {
        at += lens[i];
        buf[i + 1] = at;
      }
      _startsValid = count + 1;
    }
    return buf;
  }

  int _pieceAt(int offset) {
    final starts = _starts;
    final count = _count;
    final hint = _hint;
    if (hint < count) {
      if (starts[hint] <= offset && offset < starts[hint + 1]) {
        return hint;
      }
      final next = hint + 1;
      if (next < count && starts[next] <= offset && offset < starts[next + 1]) {
        return _hint = next;
      }
    }
    var low = 0;
    var high = count - 1;
    while (low < high) {
      final mid = (low + high + 1) >>> 1;
      if (starts[mid] <= offset) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return _hint = low;
  }

  String _part(int index, int from, int to) => _pBuf[index] == 1
      ? String.fromCharCodes(_added, _pStart[index] + from, _pStart[index] + to)
      : _original.substring(_pStart[index] + from, _pStart[index] + to);

  /// Returns the UTF-16 code unit at [offset].
  int codeUnitAt(int offset) {
    RangeError.checkValidIndex(offset, this, 'offset', length);
    final i = _pieceAt(offset);
    final at = _pStart[i] + offset - _starts[i];
    return _pBuf[i] == 1 ? _added[at] : _original.codeUnitAt(at);
  }

  /// Offset in `[start, end)` of the first unit whose entry in [table] is not
  /// zero, or `-1`.
  int indexOfAny(Uint8List table, int start, int end) {
    RangeError.checkValidRange(start, end, length);
    if (start == end) {
      return -1;
    }
    var piece = _pieceAt(start);
    var inPiece = start - _starts[piece];
    var at = start;
    while (at < end) {
      final rest = _pLen[piece] - inPiece;
      final take = end - at < rest ? end - at : rest;
      final from = _pStart[piece] + inPiece;
      final hit = _pBuf[piece] == 1
          ? indexInUnits(_added, table, from, from + take)
          : indexInString(_original, table, from, from + take);
      if (hit >= 0) {
        return at + hit - from;
      }
      at += take;
      piece++;
      inPiece = 0;
    }
    return -1;
  }

  /// Whether every UTF-16 code unit in `[start, end)` is pure ASCII
  /// (`< 0x80`), walking pieces directly without per-unit binary search.
  bool isAsciiRange(int start, int end) {
    RangeError.checkValidRange(start, end, length);
    if (start == end) {
      return true;
    }
    var pieceIdx = _pieceAt(start);
    final starts = _starts;
    var inPiece = start - starts[pieceIdx];
    var remaining = end - start;
    while (remaining > 0) {
      final avail = _pLen[pieceIdx] - inPiece;
      final take = remaining < avail ? remaining : avail;
      final base = _pStart[pieceIdx] + inPiece;
      if (_pBuf[pieceIdx] == 1) {
        final added = _added;
        for (var k = 0; k < take; k++) {
          if (added[base + k] >= 0x80) {
            return false;
          }
        }
      } else {
        final orig = _original;
        for (var k = 0; k < take; k++) {
          if (orig.codeUnitAt(base + k) >= 0x80) {
            return false;
          }
        }
      }
      remaining -= take;
      pieceIdx++;
      inPiece = 0;
    }
    return true;
  }

  /// Binds `[start, end)` directly into [scanner] without allocating a string
  /// when the range lies inside a single original piece.
  ///
  /// Returns `true` if a [String] had to be materialized.
  bool feedScanner(
    TokenScanner scanner,
    int start,
    int end, {
    bool first = false,
  }) {
    RangeError.checkValidRange(start, end, length);
    if (start == end) {
      scanner.resetRange('', 0, 0, first: first);
      return false;
    }
    final i = _pieceAt(start);
    final starts = _starts;
    final pieceStart = starts[i];
    final from = start - pieceStart;
    if (_pBuf[i] == 0 && end <= pieceStart + _pLen[i]) {
      final base = _pStart[i];
      scanner.resetRange(
        _original,
        base + from,
        base + (end - pieceStart),
        first: first,
      );
      return false;
    }
    scanner.reset(substring(start, end), first: first);
    return true;
  }

  /// Binds line `[start, rawEnd)` (trimming a trailing `\r`) directly into
  /// [scanner] without allocating a string when inside one original piece.
  ///
  /// Returns `true` if a [String] had to be materialized.
  bool feedScannerLine(
    TokenScanner scanner,
    int start,
    int rawEnd, {
    bool first = false,
  }) {
    RangeError.checkValidRange(start, rawEnd, length);
    if (start == rawEnd) {
      scanner.resetRange('', 0, 0, first: first);
      return false;
    }
    final i = _pieceAt(start);
    final starts = _starts;
    final pieceStart = starts[i];
    if (_pBuf[i] == 0 && rawEnd <= pieceStart + _pLen[i]) {
      final base = _pStart[i];
      final startAt = base + (start - pieceStart);
      var endAt = base + (rawEnd - pieceStart);
      if (endAt > startAt && _original.codeUnitAt(endAt - 1) == 0x0D) {
        endAt--;
      }
      scanner.resetRangeTrusted(_original, startAt, endAt, first: first);
      return false;
    }
    final rawLen = rawEnd - start;
    if (rawLen <= 4096) {
      final scratch = scanner.obtainAsciiScratch(rawLen);
      var written = 0;
      var ascii = true;
      var pieceIdx = i;
      var inPiece = start - pieceStart;
      while (written < rawLen && ascii) {
        final avail = _pLen[pieceIdx] - inPiece;
        final take = rawLen - written < avail ? rawLen - written : avail;
        final base = _pStart[pieceIdx] + inPiece;
        if (_pBuf[pieceIdx] == 1) {
          final added = _added;
          for (var k = 0; k < take; k++) {
            final u = added[base + k];
            if (u >= 0x80) {
              ascii = false;
              break;
            }
            scratch[written++] = u;
          }
        } else {
          final orig = _original;
          for (var k = 0; k < take; k++) {
            final u = orig.codeUnitAt(base + k);
            if (u >= 0x80) {
              ascii = false;
              break;
            }
            scratch[written++] = u;
          }
        }
        pieceIdx++;
        inPiece = 0;
      }
      if (ascii) {
        if (written > 0 && scratch[written - 1] == 0x0D) {
          written--;
        }
        scanner.resetAsciiBytesTrusted(scratch, 0, written, first: first);
        return false;
      }
    }
    var end = rawEnd;
    if (end > start && codeUnitAt(end - 1) == 0x0D) {
      end--;
    }
    scanner.reset(substring(start, end), first: first);
    return true;
  }

  /// Returns the substring `[start, end)`.
  String substring(int start, int end) {
    RangeError.checkValidRange(start, end, length);
    if (start == end) {
      return '';
    }
    var i = _pieceAt(start);
    final starts = _starts;
    final from = start - starts[i];
    if (end <= starts[i] + _pLen[i]) {
      return _part(i, from, end - starts[i]);
    }
    final out = StringBuffer(_part(i, from, _pLen[i]));
    for (i++; ; i++) {
      if (end <= starts[i] + _pLen[i]) {
        out.write(_part(i, 0, end - starts[i]));
        return out.toString();
      }
      out.write(_part(i, 0, _pLen[i]));
    }
  }

  /// Replaces `[start, end)` with [text].
  void replace(int start, int end, String text) {
    RangeError.checkValidRange(start, end, length);
    if (start != end) {
      final removed = end - start;
      final i = _pieceAt(start);
      final starts = _starts;
      final pStart = starts[i];
      final pEnd = pStart + _pLen[i];
      if (end <= pEnd && start == pStart && end == pEnd) {
        if (_pBuf[i] == 1 && _pStart[i] + _pLen[i] == _addedLength) {
          _addedLength -= _pLen[i];
        }
        _removePieces(i, i + 1);
        _invalidateFrom(i);
        _hint = i > 0 ? i - 1 : 0;
        length -= removed;
      } else if (end <= pEnd && start == pStart) {
        _pStart[i] += removed;
        _pLen[i] -= removed;
        _invalidateFrom(i);
        _hint = i;
        length -= removed;
      } else if (end <= pEnd && end == pEnd) {
        if (_pBuf[i] == 1 && _pStart[i] + _pLen[i] == _addedLength) {
          _addedLength -= removed;
        }
        _pLen[i] -= removed;
        _invalidateFrom(i);
        _hint = i;
        length -= removed;
      } else {
        final a = _cut(start);
        final b = _cut(end);
        _removePieces(a, b);
        _invalidateFrom(a);
        _hint = a > 0 ? a - 1 : 0;
        length -= removed;
      }
    }
    if (text.isNotEmpty) {
      final at = _cut(start);
      _insert(at, text);
      length += text.length;
    }
    if (_count > compactAt) {
      _merge();
      if (_count > compactAt ~/ 2) {
        _flatten();
      }
    }
  }

  void _removePieces(int from, int to) {
    final shift = to - from;
    if (shift <= 0) {
      return;
    }
    final remaining = _count - to;
    for (var k = 0; k < remaining; k++) {
      _pBuf[from + k] = _pBuf[to + k];
      _pStart[from + k] = _pStart[to + k];
      _pLen[from + k] = _pLen[to + k];
    }
    _count -= shift;
  }

  int _cut(int offset) {
    if (offset >= length) {
      return _count;
    }
    final i = _pieceAt(offset);
    final at = offset - _starts[i];
    if (at == 0) {
      return i;
    }
    _ensurePieceCap(_count + 1);
    for (var k = _count; k > i + 1; k--) {
      _pBuf[k] = _pBuf[k - 1];
      _pStart[k] = _pStart[k - 1];
      _pLen[k] = _pLen[k - 1];
    }
    _pBuf[i + 1] = _pBuf[i];
    _pStart[i + 1] = _pStart[i] + at;
    _pLen[i + 1] = _pLen[i] - at;
    _pLen[i] = at;
    _count++;
    _invalidateFrom(i);
    _hint = i + 1;
    return i + 1;
  }

  void _insert(int index, String text) {
    final n = text.length;
    if (_addedLength + n > _added.length) {
      var size = _added.length * 2;
      while (size < _addedLength + n) {
        size *= 2;
      }
      _added = Uint16List(size)..setRange(0, _addedLength, _added);
    }
    for (var i = 0; i < n; i++) {
      _added[_addedLength + i] = text.codeUnitAt(i);
    }
    final start = _addedLength;
    _addedLength += n;
    if (index > 0) {
      final before = index - 1;
      if (_pBuf[before] == 1 && _pStart[before] + _pLen[before] == start) {
        _pLen[before] += n;
        _invalidateFrom(before);
        _hint = before;
        return;
      }
    }
    _ensurePieceCap(_count + 1);
    for (var k = _count; k > index; k--) {
      _pBuf[k] = _pBuf[k - 1];
      _pStart[k] = _pStart[k - 1];
      _pLen[k] = _pLen[k - 1];
    }
    _pBuf[index] = 1;
    _pStart[index] = start;
    _pLen[index] = n;
    _count++;
    _invalidateFrom(index);
    _hint = index;
  }

  void _merge() {
    var at = 0;
    for (var i = 1; i < _count; i++) {
      if (_pBuf[at] == _pBuf[i] && _pStart[at] + _pLen[at] == _pStart[i]) {
        _pLen[at] += _pLen[i];
      } else {
        at++;
        _pBuf[at] = _pBuf[i];
        _pStart[at] = _pStart[i];
        _pLen[at] = _pLen[i];
      }
    }
    _count = at + 1;
    _startsValid = 1;
    _hint = 0;
  }

  void _flatten() {
    final text = substring(0, length);
    _original = text;
    _addedLength = 0;
    if (text.isNotEmpty) {
      _pBuf[0] = 0;
      _pStart[0] = 0;
      _pLen[0] = text.length;
      _count = 1;
    } else {
      _count = 0;
    }
    _startsValid = 1;
    _hint = 0;
  }
}
