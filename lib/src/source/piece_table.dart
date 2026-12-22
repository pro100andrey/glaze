/// Piece-table text buffer supporting zero-copy single-piece scanning:
/// [PieceTable].
library;

import 'dart:typed_data';

import '../kernel/scanner.dart';

/// Text stored as ranges over an original immutable [String] and an append-only
/// typed [Uint16List] buffer of inserted code units.
final class PieceTable {
  /// Creates a piece table initialized with [text].
  PieceTable(String text) : _original = text, length = text.length {
    if (text.isNotEmpty) {
      _pieces.add(_Piece(0, 0, text.length));
    }
  }

  /// Piece threshold triggering coalescing and occasional flattening.
  static const compactAt = 1024;

  String _original;
  var _added = Uint16List(256);
  var _addedLength = 0;
  final _pieces = <_Piece>[];
  Int32List? _offsets;
  var _hint = 0;

  /// Total length of the document in UTF-16 code units.
  int length;

  /// Number of live pieces.
  int get pieceCount => _pieces.length;

  Int32List get _starts {
    var offsets = _offsets;
    if (offsets == null) {
      offsets = Int32List(_pieces.length + 1);
      var at = 0;
      for (var i = 0; i < _pieces.length; i++) {
        offsets[i] = at;
        at += _pieces[i].length;
      }
      offsets[_pieces.length] = at;
      _offsets = offsets;
    }
    return offsets;
  }

  int _pieceAt(int offset) {
    final starts = _starts;
    final count = _pieces.length;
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

  String _part(_Piece p, int from, int to) => p.added
      ? String.fromCharCodes(_added, p.start + from, p.start + to)
      : _original.substring(p.start + from, p.start + to);

  /// Returns the UTF-16 code unit at [offset].
  int codeUnitAt(int offset) {
    RangeError.checkValidIndex(offset, this, 'offset', length);
    final i = _pieceAt(offset);
    final p = _pieces[i];
    final at = p.start + offset - _starts[i];
    return p.added ? _added[at] : _original.codeUnitAt(at);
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
    final p = _pieces[i];
    final from = start - starts[i];
    if (!p.added && end <= starts[i] + p.length) {
      scanner.resetRange(
        _original,
        p.start + from,
        p.start + (end - starts[i]),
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
    final p = _pieces[i];
    final pieceStart = starts[i];
    if (!p.added && rawEnd <= pieceStart + p.length) {
      final startAt = p.start + (start - pieceStart);
      var endAt = p.start + (rawEnd - pieceStart);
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
        final cur = _pieces[pieceIdx];
        final avail = cur.length - inPiece;
        final take = rawLen - written < avail ? rawLen - written : avail;
        final base = cur.start + inPiece;
        if (cur.added) {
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
    final first = _pieces[i];
    final from = start - starts[i];
    if (end <= starts[i] + first.length) {
      return _part(first, from, end - starts[i]);
    }
    final out = StringBuffer(_part(first, from, first.length));
    for (i++; ; i++) {
      final p = _pieces[i];
      if (end <= starts[i] + p.length) {
        out.write(_part(p, 0, end - starts[i]));
        return out.toString();
      }
      out.write(_part(p, 0, p.length));
    }
  }

  /// Replaces `[start, end)` with [text].
  void replace(int start, int end, String text) {
    RangeError.checkValidRange(start, end, length);
    if (start != end) {
      final a = _cut(start);
      final b = _cut(end);
      _pieces.removeRange(a, b);
      _offsets = null;
      _hint = 0;
      length -= end - start;
    }
    if (text.isNotEmpty) {
      _insert(_cut(start), text);
      length += text.length;
    }
    if (_pieces.length > compactAt) {
      _merge();
      if (_pieces.length > compactAt ~/ 2) {
        _flatten();
      }
    }
  }

  int _cut(int offset) {
    if (offset >= length) {
      return _pieces.length;
    }
    final i = _pieceAt(offset);
    final at = offset - _starts[i];
    if (at == 0) {
      return i;
    }
    final p = _pieces[i];
    _pieces[i] = _Piece(p.buffer, p.start, at);
    _pieces.insert(i + 1, _Piece(p.buffer, p.start + at, p.length - at));
    _offsets = null;
    _hint = 0;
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
      final before = _pieces[index - 1];
      if (before.added && before.start + before.length == start) {
        _pieces[index - 1] = _Piece(1, before.start, before.length + n);
        _offsets = null;
        _hint = 0;
        return;
      }
    }
    _pieces.insert(index, _Piece(1, start, n));
    _offsets = null;
    _hint = 0;
  }

  void _merge() {
    var at = 0;
    for (var i = 1; i < _pieces.length; i++) {
      final a = _pieces[at];
      final b = _pieces[i];
      if (a.buffer == b.buffer && a.start + a.length == b.start) {
        _pieces[at] = _Piece(a.buffer, a.start, a.length + b.length);
      } else {
        _pieces[++at] = b;
      }
    }
    _pieces.length = at + 1;
    _offsets = null;
    _hint = 0;
  }

  void _flatten() {
    final text = substring(0, length);
    _original = text;
    _addedLength = 0;
    _pieces.clear();
    if (text.isNotEmpty) {
      _pieces.add(_Piece(0, 0, text.length));
    }
    _offsets = null;
    _hint = 0;
  }
}

final class _Piece {
  const _Piece(this.buffer, this.start, this.length);

  final int buffer;
  final int start;
  final int length;

  bool get added => buffer == 1;
}
