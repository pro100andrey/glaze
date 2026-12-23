/// Zero-closure dual-backing [TokenScanner].
library;

import 'dart:typed_data';

import 'char_table.dart';
import 'lexer.dart';
import 'registry.dart';
import 'state_table.dart';
import 'token.dart';
import 'word_table.dart';

export 'lexer.dart';

/// Flag set in [TokenScanner.wordFlags] when every unit in the last scanned
/// word was lowercase ASCII (`a`–`z`).
const wordAllLower = 1;

/// Flag set in [TokenScanner.wordFlags] when the first unit after any leading
/// `_` or `$` in the last scanned word was uppercase ASCII (`A`–`Z`).
const wordStartsUpper = 2;

/// Flag set in [TokenScanner.wordFlags] when any unit in the last scanned word
/// was lowercase ASCII (`a`–`z`).
const wordHasLower = 4;

/// Zero-closure, dual-backing scanner over one line of source text.
///
/// A scanner can read either a slice of a [String] (`resetRange`) or a slice
/// of a pure-ASCII [Uint8List] (`resetAsciiBytes`) without materializing a
/// line [String]. All hot scan helpers are monomorphic and avoid closures and
/// regular expressions.
final class TokenScanner {
  /// Creates a scanner bound initially to [line].
  TokenScanner(
    String line, [
    StateTable? states,
    LanguageRegistry? registry,
  ]) : states = states ?? StateTable(),
       registry = registry ?? LanguageRegistry.standard {
    _words = _ownWords;
    _setString(line, 0, line.length);
  }

  /// Language registry consulted for embedded guests (e.g. Markdown fences).
  final LanguageRegistry registry;

  /// Shared interning table for states produced while lexing one source.
  final StateTable states;

  /// Per-line scratch slot shared by a host lexer and its embedded guests on
  /// the same line; cleared automatically on every reset.
  Object? scratch;

  final _lexerPool = List<Object?>.filled(8, null);

  /// Per-scanner reusable helper slot isolated by embedding depth so nested
  /// guest lexers never clobber a host lexer's pooled helper object.
  @pragma('vm:prefer-inline')
  Object? get lexerScratch => _lexerPool[_embedDepth < 8 ? _embedDepth : 7];

  set lexerScratch(Object? value) {
    _lexerPool[_embedDepth < 8 ? _embedDepth : 7] = value;
  }

  /// Whether lexing is currently inside a [BalancedEmbedExit] guest frame.
  @pragma('vm:prefer-inline')
  bool get isBalancedGuest => _exit != null;

  /// When `true`, [emit], [emitLength], [emitRest], and [put] only advance
  /// [pos] without writing to the packed token buffer.
  var skipTokens = false;

  /// Exact 30-bit hash computed by the most recent [scanWord] call.
  var wordHash = 0;

  /// ASCII-folded 30-bit hash computed by the most recent [scanWord] call.
  var wordFoldedHash = 0;

  /// Bit flags ([wordAllLower], [wordStartsUpper], [wordHasLower]) computed by
  /// the most recent [scanWord] call.
  var wordFlags = 0;

  /// Number of times [line] had to materialize a [String] from a range or
  /// ASCII byte slice.
  var linesSliced = 0;

  var _text = '';
  Uint8List _bytes = _emptyBytes;
  var _hasBytes = false;
  var _start = 0;
  var _len = 0;
  String? _made;

  static final _emptyBytes = Uint8List(0);
  static final _emptyWords = Uint32List(0);

  /// Materializes and caches the current line as a [String] when first asked.
  String get line {
    final made = _made;
    if (made != null) {
      return made;
    }
    linesSliced++;
    return _made = _hasBytes
        ? String.fromCharCodes(_bytes, _start, _start + _len)
        : _text.substring(_start, _start + _len);
  }

  /// Binds this scanner to the whole [line].
  void reset(String line, {bool first = false}) {
    _setString(line, 0, line.length);
    _begin(first);
  }

  /// Binds this scanner to `[start, end)` of [text] without slicing a string.
  void resetRange(String text, int start, int end, {bool first = false}) {
    RangeError.checkValidRange(start, end, text.length);
    _setString(text, start, end);
    _begin(first);
  }

  /// Binds this scanner to `[start, end)` of [text] for callers that have
  /// already computed a valid range.
  @pragma('vm:prefer-inline')
  void resetRangeTrusted(
    String text,
    int start,
    int end, {
    bool first = false,
  }) {
    if (start < 0 || end < start || end > text.length) {
      _throwRange(start, end, text.length);
    }
    _setString(text, start, end);
    _begin(first);
  }

  /// Binds this scanner to pure-ASCII `[start, end)` of [bytes] without
  /// decoding or allocating a [String].
  void resetAsciiBytes(
    Uint8List bytes,
    int start,
    int end, {
    bool first = false,
  }) {
    RangeError.checkValidRange(start, end, bytes.length);
    resetAsciiBytesTrusted(bytes, start, end, first: first);
  }

  /// Binds this scanner to pure-ASCII `[start, end)` of [bytes] for callers
  /// that have already computed a valid range.
  @pragma('vm:prefer-inline')
  void resetAsciiBytesTrusted(
    Uint8List bytes,
    int start,
    int end, {
    bool first = false,
  }) {
    if (start < 0 || end < start || end > bytes.length) {
      _throwRange(start, end, bytes.length);
    }
    _text = '';
    _bytes = bytes;
    _hasBytes = true;
    _start = start;
    var len = end - start;
    if (len > maxTokenizedLineLength) {
      len = maxTokenizedLineLength;
    }
    _len = len;
    _made = null;
    _begin(first);
  }

  @pragma('vm:never-inline')
  static Never _throwRange(int start, int end, int length) {
    RangeError.checkValidRange(start, end, length);
    throw StateError('unreachable: [$start, $end) of $length is valid');
  }

  void _setString(String text, int start, int end) {
    _text = text;
    _bytes = _emptyBytes;
    _hasBytes = false;
    _start = start;
    var len = end - start;
    if (len > maxTokenizedLineLength) {
      final high = text.codeUnitAt(start + maxTokenizedLineLength - 1);
      len = high >= 0xD800 && high < 0xDC00
          ? maxTokenizedLineLength - 1
          : maxTokenizedLineLength;
    }
    _len = len;
    _made = start == 0 && len == text.length ? text : null;
  }

  void _begin(bool first) {
    _lineId = ++_lineIds;
    _first = first;
    _pos = 0;
    _words = _ownWords;
    _base = 0;
    _out = 0;
    _lastKind = -1;
    scratch = null;
    _exit = null;
    _exited = false;
    _balance = 0;
  }

  /// A number that is new for every line, and for every part of one that
  /// [embed] shows a guest as a line of its own.
  ///
  /// With it a lexer can keep what it learned about a line, for example that a
  /// look-ahead found nothing, while hosts and guests take turns on the line.
  int get lineId => _lineId;
  var _lineId = 0;
  var _lineIds = 0;

  /// Whether this is the first line of its source (for `#!` or front matter).
  bool get isFirstLine => _first;
  var _first = false;

  /// Current UTF-16 offset within the line.
  int get pos => _pos;
  var _pos = 0;

  /// Advances [pos] by [n] units without emitting a token.
  @pragma('vm:prefer-inline')
  void advance([int n = 1]) {
    _pos = _checkOffset(_pos + n);
  }

  /// Length of the visible line in UTF-16 code units (at most
  /// [maxTokenizedLineLength]).
  @pragma('vm:prefer-inline')
  int get length => _len;

  /// Whether lexing has reached or passed [length].
  @pragma('vm:prefer-inline')
  bool get atEnd => _pos >= _len;

  // Members marked `vm:unsafe:no-bounds-checks` read the backing store without
  // a check per unit. They rely on two facts: `[_start, _start + _len)` lies in
  // the backing store, which every reset verifies and [_len] only shrinks from,
  // and the first index read is not negative, which [_checkOffset] and
  // [advance] verify once per call.

  /// Returns [index] unless it is negative.
  @pragma('vm:prefer-inline')
  static int _checkOffset(int index) =>
      index < 0 ? _throwNegative(index) : index;

  @pragma('vm:never-inline')
  static Never _throwNegative(int index) =>
      throw RangeError.range(index, 0, null, 'index');

  /// Raw code unit read at line-relative [index], which the caller has proven
  /// to be in `[0, _len)`.
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int _rawAt(int index) =>
      _hasBytes ? _bytes[_start + index] : _text.codeUnitAt(_start + index);

  /// Code unit at [index], or `-1` outside `[0, length)`.
  @pragma('vm:prefer-inline')
  int unitAt(int index) => index >= 0 && index < _len ? _rawAt(index) : -1;

  /// Code unit at [pos], or `-1` at end of line.
  @pragma('vm:prefer-inline')
  int get current => _pos < _len ? _rawAt(_pos) : -1;

  /// Code unit at `pos + offset`, or `-1` outside `[0, length)`.
  @pragma('vm:prefer-inline')
  int peek(int offset) {
    final i = _pos + offset;
    return i >= 0 && i < _len ? _rawAt(i) : -1;
  }

  /// End offset of the character starting at [index] (2 units for a valid
  /// surrogate pair, otherwise 1).
  ///
  /// A high surrogate with no low surrogate after it counts as one unit, so the
  /// unit that follows is still seen by the caller.
  @pragma('vm:prefer-inline')
  int characterEnd(int index) {
    if (index >= _len) {
      return index;
    }
    if (_hasBytes) {
      return index + 1;
    }
    final unit = _text.codeUnitAt(_start + index);
    if (unit < 0xD800 || unit >= 0xDC00 || index + 1 >= _len) {
      return index + 1;
    }
    final next = _text.codeUnitAt(_start + index + 1);
    return next >= 0xDC00 && next < 0xE000 ? index + 2 : index + 1;
  }

  // ---- Zero-closure scanning primitives ----

  /// Returns the first offset from [from] (default [pos]) that is not space or
  /// tab.
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int skipBlanks([int? from]) {
    var i = _checkOffset(from ?? _pos);
    final len = _len;
    if (_hasBytes) {
      final b = _bytes;
      final s = _start;
      while (i < len) {
        final c = b[s + i];
        if (c != 0x20 && c != 0x09) {
          break;
        }
        i++;
      }
      return i;
    }
    final t = _text;
    final s = _start;
    while (i < len) {
      final c = t.codeUnitAt(s + i);
      if (c != 0x20 && c != 0x09) {
        break;
      }
      i++;
    }
    return i;
  }

  /// Returns the first offset from [from] (default [pos]) whose character-class
  /// flags do not intersect [mask].
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int scanFlags(int mask, [int? from]) {
    var i = _checkOffset(from ?? _pos);
    final len = _len;
    final flags = asciiFlags;
    if (_hasBytes) {
      final b = _bytes;
      final s = _start;
      while (i < len) {
        if ((flags[b[s + i]] & mask) == 0) {
          break;
        }
        i++;
      }
      return i;
    }
    final t = _text;
    final s = _start;
    while (i < len) {
      final c = t.codeUnitAt(s + i);
      if (c < 128 ? (flags[c] & mask) == 0 : (nonAsciiIdentFlags & mask) == 0) {
        break;
      }
      i++;
    }
    return i;
  }

  /// Scans from [from] (default [pos]) while the code unit is non-ASCII (unless
  /// [stopNonAscii] is `true`) or marked `0` in [stopTable] (a 128-byte lookup
  /// table).
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int scanOutsideTable(
    Uint8List stopTable, [
    int? from,
    bool stopNonAscii = false,
  ]) {
    var i = _checkOffset(from ?? _pos);
    final len = _len;
    final units = stopTable.length;
    final s = _start;
    if (_hasBytes) {
      final b = _bytes;
      while (i < len) {
        final c = b[s + i];
        if (c < units && stopTable[c] != 0) {
          break;
        }
        i++;
      }
      return i;
    }
    final t = _text;
    if (stopNonAscii) {
      while (i < len) {
        final c = t.codeUnitAt(s + i);
        if (c >= units || stopTable[c] != 0) {
          break;
        }
        i++;
      }
    } else {
      while (i < len) {
        final c = t.codeUnitAt(s + i);
        if (c < units && stopTable[c] != 0) {
          break;
        }
        i++;
      }
    }
    return i;
  }

  /// Advances from [from] (default [pos]) over identifier continuation units.
  @pragma('vm:prefer-inline')
  int scanIdentifier([int? from]) => scanFlags(charIdentPart, from);

  /// Advances from [from] (default [pos]) over identifier units including `$`.
  @pragma('vm:prefer-inline')
  int scanDollarIdentifier([int? from]) => scanFlags(charDollarIdentPart, from);

  /// Scans an identifier starting at [pos] in a single pass, populating
  /// [wordHash], [wordFoldedHash], and [wordFlags], and returning its end
  /// offset.
  @pragma('vm:unsafe:no-bounds-checks')
  int scanWord({bool allowDollar = false}) {
    var i = _pos;
    final len = _len;
    final partMask = allowDollar ? charDollarIdentPart : charIdentPart;
    final flagsTable = asciiFlags;
    var h = 0;
    var fh = 0;
    var wf = wordAllLower;
    var sawFirstNonPrefix = false;
    final start = _start;
    if (_hasBytes) {
      final b = _bytes;
      if (i < len) {
        final c0 = b[start + i];
        if (c0 >= 0x61 && c0 <= 0x7A) {
          h = c0;
          i++;
          while (i < len) {
            final c = b[start + i];
            if (c < 0x61 || c > 0x7A) {
              break;
            }
            h = (h * 31 + c) & 0x3FFFFFFF;
            i++;
          }
          if (i >= len || (flagsTable[b[start + i]] & partMask) == 0) {
            wordHash = h;
            wordFoldedHash = h;
            wordFlags = wordAllLower | wordHasLower;
            return i;
          }
          fh = h;
          while (i < len) {
            final c = b[start + i];
            if ((flagsTable[c] & partMask) == 0) {
              break;
            }
            h = (h * 31 + c) & 0x3FFFFFFF;
            fh = (fh * 31 + foldAscii(c)) & 0x3FFFFFFF;
            i++;
          }
          wordHash = h;
          wordFoldedHash = fh;
          wordFlags = wordHasLower;
          return i;
        } else if (c0 >= 0x41 && c0 <= 0x5A) {
          h = c0;
          fh = c0 | 0x20;
          wf = wordStartsUpper;
          i++;
          while (i < len) {
            final c = b[start + i];
            if ((flagsTable[c] & partMask) == 0) {
              break;
            }
            h = (h * 31 + c) & 0x3FFFFFFF;
            fh = (fh * 31 + foldAscii(c)) & 0x3FFFFFFF;
            if (c >= 0x61 && c <= 0x7A) {
              wf = wordStartsUpper | wordHasLower;
            }
            i++;
          }
          wordHash = h;
          wordFoldedHash = fh;
          wordFlags = wf;
          return i;
        }
      }
      while (i < len) {
        final c = b[start + i];
        if ((flagsTable[c] & partMask) == 0) {
          break;
        }
        h = (h * 31 + c) & 0x3FFFFFFF;
        fh = (fh * 31 + foldAscii(c)) & 0x3FFFFFFF;
        if (c >= 0x61 && c <= 0x7A) {
          wf |= wordHasLower;
        } else {
          wf &= ~wordAllLower;
        }
        if (!sawFirstNonPrefix && c != 0x5F && c != 0x24) {
          sawFirstNonPrefix = true;
          if (c >= 0x41 && c <= 0x5A) {
            wf |= wordStartsUpper;
          }
        }
        i++;
      }
    } else {
      final t = _text;
      if (i < len) {
        final c0 = t.codeUnitAt(start + i);
        if (c0 >= 0x61 && c0 <= 0x7A) {
          h = c0;
          i++;
          while (i < len) {
            final c = t.codeUnitAt(start + i);
            if (c < 0x61 || c > 0x7A) {
              break;
            }
            h = (h * 31 + c) & 0x3FFFFFFF;
            i++;
          }
          if (i >= len) {
            wordHash = h;
            wordFoldedHash = h;
            wordFlags = wordAllLower | wordHasLower;
            return i;
          }
          final next = t.codeUnitAt(start + i);
          if (next < 128 && (flagsTable[next] & partMask) == 0) {
            wordHash = h;
            wordFoldedHash = h;
            wordFlags = wordAllLower | wordHasLower;
            return i;
          }
          fh = h;
          while (i < len) {
            final c = t.codeUnitAt(start + i);
            if (c < 128 && (flagsTable[c] & partMask) == 0) {
              break;
            }
            h = (h * 31 + c) & 0x3FFFFFFF;
            fh = (fh * 31 + foldAscii(c)) & 0x3FFFFFFF;
            i++;
          }
          wordHash = h;
          wordFoldedHash = fh;
          wordFlags = wordHasLower;
          return i;
        } else if (c0 >= 0x41 && c0 <= 0x5A) {
          h = c0;
          fh = c0 | 0x20;
          wf = wordStartsUpper;
          i++;
          while (i < len) {
            final c = t.codeUnitAt(start + i);
            if (c < 128 && (flagsTable[c] & partMask) == 0) {
              break;
            }
            h = (h * 31 + c) & 0x3FFFFFFF;
            fh = (fh * 31 + foldAscii(c)) & 0x3FFFFFFF;
            if (c >= 0x61 && c <= 0x7A) {
              wf = wordStartsUpper | wordHasLower;
            }
            i++;
          }
          wordHash = h;
          wordFoldedHash = fh;
          wordFlags = wf;
          return i;
        }
      }
      while (i < len) {
        final c = t.codeUnitAt(start + i);
        if (c < 128 && (flagsTable[c] & partMask) == 0) {
          break;
        }
        h = (h * 31 + c) & 0x3FFFFFFF;
        fh = (fh * 31 + foldAscii(c)) & 0x3FFFFFFF;
        if (c >= 0x61 && c <= 0x7A) {
          wf |= wordHasLower;
        } else {
          wf &= ~wordAllLower;
        }
        if (!sawFirstNonPrefix && c != 0x5F && c != 0x24) {
          sawFirstNonPrefix = true;
          if (c >= 0x41 && c <= 0x5A) {
            wf |= wordStartsUpper;
          }
        }
        i++;
      }
    }
    wordHash = h;
    wordFoldedHash = fh;
    wordFlags = wf;
    return i;
  }

  /// Looks up `[start, end)` in [table] reusing the hash from [scanWord].
  @pragma('vm:prefer-inline')
  int lookupLastWord(WordTable table, int start, int end) {
    final hash = table.caseless ? wordFoldedHash : wordHash;
    return _hasBytes
        ? table.lookupAscii(_bytes, _start + start, _start + end, hash)
        : table.lookupString(_text, _start + start, _start + end, hash);
  }

  /// Looks up `[from, to)` of the line in [table].
  @pragma('vm:prefer-inline')
  int lookupRange(WordTable table, int from, int to) => _hasBytes
      ? table.lookupAscii(_bytes, _start + from, _start + to)
      : table.lookupString(_text, _start + from, _start + to);

  /// Whether `[from, to)` of the line is in [words].
  @pragma('vm:prefer-inline')
  bool hasWord(WordSet words, int from, int to) =>
      lookupRange(words.table, from, to) != 0;

  /// Advances from [from] (default [pos]) while the code unit equals [unit].
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int scanRunOf(int unit, [int? from]) {
    var i = _checkOffset(from ?? _pos);
    final len = _len;
    final s = _start;
    if (_hasBytes) {
      final b = _bytes;
      while (i < len && b[s + i] == unit) {
        i++;
      }
      return i;
    }
    final t = _text;
    while (i < len && t.codeUnitAt(s + i) == unit) {
      i++;
    }
    return i;
  }

  /// Finds the next occurrence of single code unit [unit] from [from] (default
  /// [pos]), or `-1` if absent.
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int indexOfChar(int unit, [int? from]) {
    var i = _checkOffset(from ?? _pos);
    final len = _len;
    final s = _start;
    if (_hasBytes) {
      final b = _bytes;
      while (i < len) {
        if (b[s + i] == unit) {
          return i;
        }
        i++;
      }
      return -1;
    }
    final t = _text;
    while (i < len) {
      if (t.codeUnitAt(s + i) == unit) {
        return i;
      }
      i++;
    }
    return -1;
  }

  /// Scans from [from] (default [pos]) until reaching [a] or [b], or [length].
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int scanUntil2(int a, int b, [int? from]) {
    var i = _checkOffset(from ?? _pos);
    final len = _len;
    final s = _start;
    if (_hasBytes) {
      final bytes = _bytes;
      while (i < len) {
        final c = bytes[s + i];
        if (c == a || c == b) {
          break;
        }
        i++;
      }
      return i;
    }
    final t = _text;
    while (i < len) {
      final c = t.codeUnitAt(s + i);
      if (c == a || c == b) {
        break;
      }
      i++;
    }
    return i;
  }

  /// Scans from [from] (default [pos]) until reaching [a], [b], or [c], or
  /// [length].
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int scanUntil3(int a, int b, int c, [int? from]) {
    var i = _checkOffset(from ?? _pos);
    final len = _len;
    final s = _start;
    if (_hasBytes) {
      final bytes = _bytes;
      while (i < len) {
        final u = bytes[s + i];
        if (u == a || u == b || u == c) {
          break;
        }
        i++;
      }
      return i;
    }
    final t = _text;
    while (i < len) {
      final u = t.codeUnitAt(s + i);
      if (u == a || u == b || u == c) {
        break;
      }
      i++;
    }
    return i;
  }

  /// Scans from [from] (default [pos]) until reaching [a], [b], [c], or [d],
  /// or [length].
  @pragma('vm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  int scanUntil4(int a, int b, int c, int d, [int? from]) {
    var i = _checkOffset(from ?? _pos);
    final len = _len;
    final s = _start;
    if (_hasBytes) {
      final bytes = _bytes;
      while (i < len) {
        final u = bytes[s + i];
        if (u == a || u == b || u == c || u == d) {
          break;
        }
        i++;
      }
      return i;
    }
    final t = _text;
    while (i < len) {
      final u = t.codeUnitAt(s + i);
      if (u == a || u == b || u == c || u == d) {
        break;
      }
      i++;
    }
    return i;
  }

  /// Finds the closing long-bracket delimiter `]` + (`=` * [level]) + `]`
  /// starting at or after [from], returning the offset of its first `]` or
  /// `-1` without allocating a string.
  int indexOfClosingBracket(int from, int level) {
    final needed = level + 2;
    final limit = _len - needed;
    var i = from;
    while (i <= limit) {
      final close = indexOfChar(0x5D, i);
      if (close < 0 || close > limit) {
        return -1;
      }
      if (hasClosingBracketRun(close, level)) {
        return close;
      }
      i = close + 1;
    }
    return -1;
  }

  /// Whether `]` followed by exactly [level] `=` characters and `]` occurs at
  /// [at], with zero allocations.
  bool hasClosingBracketRun(int at, int level) {
    if (at < 0 || level < 0 || at + level + 2 > _len || _rawAt(at) != 0x5D) {
      return false;
    }
    for (var k = 1; k <= level; k++) {
      if (_rawAt(at + k) != 0x3D) {
        return false;
      }
    }
    return _rawAt(at + level + 1) == 0x5D;
  }

  /// Whether [text] matches the line at [index].
  @pragma('vm:unsafe:no-bounds-checks')
  bool startsWithAt(String text, int index) {
    final n = text.length;
    if (index < 0 || index + n > _len) {
      return false;
    }
    final base = _start + index;
    if (_hasBytes) {
      final b = _bytes;
      for (var i = 0; i < n; i++) {
        if (b[base + i] != text.codeUnitAt(i)) {
          return false;
        }
      }
      return true;
    }
    final t = _text;
    for (var i = 0; i < n; i++) {
      if (t.codeUnitAt(base + i) != text.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }

  /// Whether [text] matches at `pos + offset`.
  @pragma('vm:prefer-inline')
  bool startsWith(String text, [int offset = 0]) =>
      startsWithAt(text, _pos + offset);

  /// Whether `[from, to)` of the line equals [word].
  @pragma('vm:prefer-inline')
  bool isWord(int from, int to, String word) =>
      to - from == word.length && startsWithAt(word, from);

  /// Whether lowercase ASCII [lower] matches the line at [at] in any ASCII
  /// case.
  @pragma('vm:unsafe:no-bounds-checks')
  bool hasLowerAt(String lower, int at) {
    final n = lower.length;
    if (at < 0 || at + n > _len) {
      return false;
    }
    final base = _start + at;
    if (_hasBytes) {
      final b = _bytes;
      for (var i = 0; i < n; i++) {
        if (foldAscii(b[base + i]) != lower.codeUnitAt(i)) {
          return false;
        }
      }
      return true;
    }
    final t = _text;
    for (var i = 0; i < n; i++) {
      if (foldAscii(t.codeUnitAt(base + i)) != lower.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }

  /// Whether `[from, to)` starts with an uppercase ASCII letter after any
  /// leading `_` or `$`.
  @pragma('vm:prefer-inline')
  bool startsWithCapitalAt(int from, int to) => _hasBytes
      ? startsWithCapitalAscii(_bytes, _start + from, _start + to)
      : startsWithCapital(_text, _start + from, _start + to);

  /// Finds the next occurrence of [text] on this line at or after [from], or
  /// `-1`.
  ///
  /// The backing string holds the whole source, so `String.indexOf` would run
  /// past the end of the line on every miss and cost O(source) per line.
  @pragma('vm:unsafe:no-bounds-checks')
  int indexFrom(String text, int from) {
    final n = text.length;
    if (n == 0) {
      return from <= _len ? from : -1;
    }
    final first = text.codeUnitAt(0);
    if (n == 1) {
      return indexOfChar(first, from);
    }
    final second = text.codeUnitAt(1);
    _checkOffset(from);
    final last = _start + _len - n;
    if (_hasBytes) {
      final b = _bytes;
      for (var i = _start + from; i <= last; i++) {
        if (b[i] == first &&
            b[i + 1] == second &&
            (n == 2 || startsWithAt(text, i - _start))) {
          return i - _start;
        }
      }
      return -1;
    }
    final t = _text;
    for (var i = _start + from; i <= last; i++) {
      if (t.codeUnitAt(i) == first &&
          t.codeUnitAt(i + 1) == second &&
          (n == 2 || t.startsWith(text, i))) {
        return i - _start;
      }
    }
    return -1;
  }

  /// Finds the next occurrence of [text] from [pos], or `-1`.
  @pragma('vm:prefer-inline')
  int indexOf(String text) => indexFrom(text, _pos);

  /// Returns `[from, to)` of the line as a [String].
  String substring(int from, int to) {
    RangeError.checkValidRange(from, to, _len);
    return _hasBytes
        ? String.fromCharCodes(_bytes, _start + from, _start + to)
        : _text.substring(_start + from, _start + to);
  }

  /// Returns the end offset of a C-like numeric literal at [pos], or [pos] if
  /// no number begins there.
  int numberEnd() {
    var i = _pos;
    final first = current;
    if (first == 0x30 && i + 1 < _len) {
      final prefix = _rawAt(i + 1) | 0x20;
      if (prefix == 0x78 || prefix == 0x62 || prefix == 0x6F) {
        return scanFlags(charIdentPart, i + 2);
      }
    }
    if (isDigitUnit(first)) {
      i = scanFlags(charDigitSep, i);
    } else if (first != 0x2E || !isDigitUnit(peek(1))) {
      return _pos;
    }
    if (unitAt(i) == 0x2E && isDigitUnit(unitAt(i + 1))) {
      i = scanFlags(charDigitSep, i + 1);
    }
    if ((unitAt(i) | 0x20) == 0x65) {
      var j = i + 1;
      if (unitAt(j) == 0x2B || unitAt(j) == 0x2D) {
        j++;
      }
      if (isDigitUnit(unitAt(j))) {
        i = scanFlags(charDigitSep, j);
      }
    }
    return scanFlags(charIdentPart, i);
  }

  // ---- Packed token output ----

  var _ownWords = Uint32List(32);
  Uint32List _words = _emptyWords;
  var _base = 0;

  /// Index in [_words] the next token is written to.
  var _out = 0;

  /// Kind index of the last token of this line, or `-1` before the first one.
  var _lastKind = -1;
  Uint8List _asciiScratch = _emptyBytes;

  /// Binds token emission directly into [arena] starting at [offset], avoiding
  /// a post-line copy until the line either ends or spills past `arena.length`.
  @pragma('vm:prefer-inline')
  void bindArena(Uint32List arena, int offset) {
    _words = arena;
    _base = offset;
    _out = offset;
    _lastKind = -1;
  }

  /// Detaches any externally bound output arena, restoring the scanner's
  /// internal token buffer.
  @pragma('vm:prefer-inline')
  void unbindArena() {
    if (isInBoundArena) {
      _words = _ownWords;
      _base = 0;
      _out = 0;
      _lastKind = -1;
    }
  }

  /// Whether tokens for the current line are still written directly into an
  /// externally bound arena (i.e. did not spill).
  @pragma('vm:prefer-inline')
  bool get isInBoundArena => !identical(_words, _ownWords);

  /// Returns a reusable scratch [Uint8List] of at least [minCapacity] bytes
  /// owned by this scanner for assembling multi-piece ASCII lines.
  Uint8List obtainAsciiScratch(int minCapacity) {
    final buf = _asciiScratch;
    if (buf.length >= minCapacity) {
      return buf;
    }
    var size = buf.isEmpty ? 256 : buf.length * 2;
    while (size < minCapacity) {
      size *= 2;
    }
    return _asciiScratch = Uint8List(size);
  }

  /// Current byte size of the scanner's reusable packed token and scratch
  /// buffers.
  int get bufferBytes => _ownWords.lengthInBytes + _asciiScratch.lengthInBytes;

  /// Releases oversized token and scratch buffers back to their baselines.
  void trim() {
    if (_ownWords.length > _keptWords) {
      final bound = isInBoundArena;
      _ownWords = Uint32List(32);
      if (!bound) {
        _words = _ownWords;
        _base = 0;
        _out = 0;
        _lastKind = -1;
      }
    }
    if (_asciiScratch.length > _keptWords) {
      _asciiScratch = _emptyBytes;
    }
  }

  static const _keptWords = 4096;

  /// Emits `[pos, end)` as [kind] and moves [pos] to [end].
  ///
  /// Adjacent runs of the same [kind] merge into a single word. When
  /// [skipTokens] is `true`, only [pos] advances.
  @pragma('vm:prefer-inline')
  void emit(TokenKind kind, int end) {
    assert(end >= _pos && end <= _len, 'emit to $end from $_pos');
    if (end <= _pos) {
      return;
    }
    if (skipTokens) {
      _pos = end;
      return;
    }
    final k = kind.index;
    final out = _out;
    final word = (end << 8) | k;
    if (k == _lastKind) {
      _words[out - 1] = word;
    } else {
      final words = _words;
      if (out == words.length) {
        _growOrSpill(word);
      } else {
        words[out] = word;
        _out = out + 1;
      }
      _lastKind = k;
    }
    _pos = end;
  }

  @pragma('vm:never-inline')
  void _growOrSpill(int packedWord) {
    final base = _base;
    final count = _out - base;
    final nextSize = count < 16 ? 32 : count * 2;
    if (!identical(_words, _ownWords) && nextSize < _ownWords.length) {
      _ownWords.setRange(0, count, _words, base);
    } else {
      _ownWords = Uint32List(nextSize)..setRange(0, count, _words, base);
    }
    _words = _ownWords;
    _base = 0;
    _words[count] = packedWord;
    _out = count + 1;
  }

  /// Emits `[pos, pos + length)` as [kind].
  @pragma('vm:prefer-inline')
  void emitLength(TokenKind kind, int length) => emit(kind, _pos + length);

  /// Emits `[pos, length)` as [kind].
  @pragma('vm:prefer-inline')
  void emitRest(TokenKind kind) => emit(kind, _len);

  /// Emits `[start, end)` as [kind], filling any gap `[pos, start)` as plain.
  @pragma('vm:prefer-inline')
  void put(TokenKind kind, int start, int end) {
    if (end <= start || end <= _pos) {
      return;
    }
    if (start > _pos) {
      emit(TokenKind.plain, start);
    }
    emit(kind, end);
  }

  /// Number of explicit packed token words (excluding an implicit trailing
  /// plain token).
  int get packedCount {
    final count = _out - _base;
    // Kind 0 is plain; nothing emitted leaves -1.
    return _lastKind == 0 ? count - 1 : count;
  }

  /// Copies the explicit packed tokens of this line into [dst] at [dstOffset]
  /// and returns the number of words copied.
  @pragma('vm:prefer-inline')
  int copyPackedInto(Uint32List dst, int dstOffset) {
    final count = packedCount;
    final words = _words;
    final base = _base;
    for (var i = 0; i < count; i++) {
      dst[dstOffset + i] = words[base + i];
    }
    return count;
  }

  /// A zero-copy [LineTokens] view over this scanner's internal buffer, valid
  /// until the next [reset], [resetRange], [resetAsciiBytes], or [emit].
  LineTokens get packed => LineTokens(_words, _base, packedCount);

  /// Materializes the current line's tokens into [Token] instances.
  List<Token> tokens() => packed.toTokens(line);

  // ---- Embedded guest language protocol ----

  BalancedEmbedExit? _exit;
  var _balance = 0;
  var _exited = false;
  var _embedDepth = 0;
  LexStateNode? _suspended;

  /// Delegates the rest of the line (up to [exit]) to guest [lexer].
  ///
  /// Returns [frame] updated with the guest's ending state when the guest
  /// continues past this line, or [LexStateNode.parent] when [exit] ended it.
  ///
  /// With [rebase] the guest sees the text from [pos] on as a whole line that
  /// starts at offset `0`, as behind the `> ` of a Markdown quote.
  LexStateNode? embed(
    Lexer lexer,
    LexStateNode frame,
    EmbedExit exit, {
    bool rebase = false,
  }) {
    if (_embedDepth >= StateTable.maxDepth) {
      emitRest(TokenKind.plain);
      return frame;
    }
    _embedDepth++;
    final fullLength = _len;
    final fullMade = _made;
    final outerExit = _exit;
    final outerBalance = _balance;
    final outerExited = _exited;
    final outerId = _lineId;
    var rawEnd = fullLength;
    switch (exit) {
      case RawEmbedExit():
        rawEnd = exit.findExit(this, _pos, fullLength, frame);
        if (rawEnd < _pos || rawEnd > fullLength) {
          rawEnd = fullLength;
        }
        _exit = null;
      case BalancedEmbedExit():
        _exit = exit;
        _balance = frame.flags;
    }
    _exited = false;
    if (rawEnd < fullLength) {
      _len = rawEnd;
      _made = null;
    }
    final shift = rebase ? _pos : 0;
    if (rawEnd < fullLength || shift > 0) {
      _lineId = ++_lineIds;
    }
    final kept = _out - _base;
    final keptKind = _lastKind;
    if (shift > 0) {
      _start += shift;
      _len -= shift;
      _pos = 0;
      _made = null;
      _lastKind = -1;
    }
    final innerId = states.idOf(frame.inner);
    final guest = skipTokens
        ? lexer.skipLine(this, innerId)
        : lexer.lexLine(this, innerId);
    final ended = _exited || rawEnd < fullLength;
    emitRest(TokenKind.plain);
    if (shift > 0) {
      _start -= shift;
      _pos += shift;
      _shiftTokens(_base + kept, shift, keptKind);
    }
    final flags = exit is BalancedEmbedExit ? _balance : frame.flags;
    _lineId = outerId;
    _embedDepth--;
    _len = fullLength;
    _made = fullMade;
    _exit = outerExit;
    _balance = outerBalance;
    _exited = outerExited;
    if (ended) {
      _suspended = exit is RawEmbedExit
          ? frame.withInner(states[guest], flags: flags)
          : null;
      return frame.parent;
    }
    _suspended = null;
    return frame.withInner(states[guest], flags: flags);
  }

  /// Moves the tokens from [first] on by [shift] units, joining the first of
  /// them to the token before it when that has the same kind, [before].
  void _shiftTokens(int first, int shift, int before) {
    if (_out == first) {
      _lastKind = before;
      return;
    }
    final words = _words;
    for (var i = first; i < _out; i++) {
      words[i] += shift << 8;
    }
    if (before >= 0 && (words[first] & 0xFF) == before) {
      for (var i = first; i < _out; i++) {
        words[i - 1] = words[i];
      }
      _out--;
    }
  }

  /// Ending bracket balance of the most recent unclosed [embedBalanced] call.
  var embedBalance = 0;

  /// Ending guest state of the most recent unclosed [embedBalanced] call.
  StateId embedGuest = StateId.root;

  /// Runs guest [lexer] inside [exit] starting with [balance] and [inner].
  ///
  /// Returns `true` when [exit]'s unmatched closing bracket was reached on
  /// this line (leaving [pos] at that closing bracket), or `false` when the
  /// guest continues past end-of-line (populating [embedBalance] and
  /// [embedGuest]).
  bool embedBalanced(
    Lexer lexer,
    BalancedEmbedExit exit, {
    int balance = 0,
    StateId inner = StateId.root,
    bool skip = false,
  }) {
    if (_embedDepth >= StateTable.maxDepth) {
      emitRest(TokenKind.plain);
      embedBalance = balance;
      embedGuest = inner;
      return false;
    }
    _embedDepth++;
    final fullLength = _len;
    final fullMade = _made;
    final outerExit = _exit;
    final outerBalance = _balance;
    final outerExited = _exited;
    _exit = exit;
    _balance = balance;
    _exited = false;
    final guest = skipTokens || skip
        ? lexer.skipLine(this, inner)
        : lexer.lexLine(this, inner);
    final ended = _exited;
    emitRest(TokenKind.plain);
    final endBalance = _balance;
    _embedDepth--;
    _len = fullLength;
    _made = fullMade;
    _exit = outerExit;
    _balance = outerBalance;
    _exited = outerExited;
    _suspended = null;
    if (!ended) {
      embedBalance = endBalance;
      embedGuest = guest;
    }
    return ended;
  }

  /// Suspended host frame with the guest's state after a [RawEmbedExit] cut
  /// the guest short, or `null` after any other [embed].
  LexStateNode? get suspended => _suspended;

  /// Updates bracket nesting when lexing code inside a [BalancedEmbedExit].
  ///
  /// Returns `true` when an unmatched closing bracket ends the guest, clamping
  /// [length] to [pos] so the host can consume the delimiter.
  @pragma('vm:prefer-inline')
  bool balance() {
    final exit = _exit;
    if (exit == null) {
      return false;
    }
    final c = current;
    if (c == exit.openChar) {
      _balance++;
    } else if (c == exit.closeChar) {
      if (_balance == 0) {
        _len = _pos;
        _made = null;
        _exited = true;
        return true;
      }
      _balance--;
    }
    return false;
  }
}
