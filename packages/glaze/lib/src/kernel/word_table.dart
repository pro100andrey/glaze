/// Byte-backed open-addressed keyword lookup tables: [WordTable] and [WordSet].
library;

import 'dart:typed_data';

import 'char_table.dart';

/// A compact, pointer-free lookup table mapping ASCII words to positive 30-bit
/// integer tags or bitmasks (`0` means absent).
///
/// All words live contiguously in one [Uint8List], indexed by two
/// open-addressed typed arrays (`_slotMeta` and `_slotTag`). Two 31-bit length
/// masks filter impossible lengths in a single bitwise test with zero shifts
/// of 32 or more bits, keeping execution fast and identical across VM, AOT,
/// Wasm, and JS.
final class WordTable {
  /// Builds a table from [tagged] word-to-tag pairs (tags must be non-zero).
  ///
  /// When [caseless] is `true`, words are stored in ASCII lowercase and lookups
  /// match any ASCII casing.
  factory WordTable.of(Map<String, int> tagged, {bool caseless = false}) {
    final merged = <String, int>{};
    for (final entry in tagged.entries) {
      final word = caseless ? entry.key.toLowerCase() : entry.key;
      assert(entry.value != 0, 'WordTable tag for "$word" must be non-zero');
      merged[word] = (merged[word] ?? 0) | entry.value;
    }
    return WordTable._build(merged, caseless: caseless);
  }

  /// Builds a single-tag table from [words].
  factory WordTable.set(
    Iterable<String> words, {
    int tag = 1,
    bool caseless = false,
  }) {
    assert(tag != 0, 'WordTable tag must be non-zero');
    final merged = <String, int>{};
    for (final raw in words) {
      if (raw.isEmpty) {
        continue;
      }
      final word = caseless ? raw.toLowerCase() : raw;
      merged[word] = tag;
    }
    return WordTable._build(merged, caseless: caseless);
  }

  /// Builds a single-tag table from space-separated [text].
  factory WordTable.split(
    String text, {
    int tag = 1,
    bool caseless = false,
  }) => WordTable.set(
    text.split(' ').where((w) => w.isNotEmpty),
    tag: tag,
    caseless: caseless,
  );

  /// Combines multiple `(words, roleBitmask)` groups into one table, OR-ing
  /// bitmasks when a word belongs to more than one group.
  factory WordTable.combine(
    List<(Iterable<String>, int)> groups, {
    bool caseless = false,
  }) {
    final merged = <String, int>{};
    for (final (words, tag) in groups) {
      assert(tag != 0, 'WordTable group tag must be non-zero');
      for (final raw in words) {
        if (raw.isEmpty) {
          continue;
        }
        final word = caseless ? raw.toLowerCase() : raw;
        merged[word] = (merged[word] ?? 0) | tag;
      }
    }
    return WordTable._build(merged, caseless: caseless);
  }

  WordTable._(
    this._bytes,
    this._slotMeta,
    this._slotTag,
    this._mask,
    this._lenMask0,
    this._lenMask1,
    this._hasLong,
    this._firstLowerMask,
    this._firstUpperMask,
    this._hasOtherStart,
    this.caseless,
    this._extra,
  );

  factory WordTable._build(
    Map<String, int> merged, {
    required bool caseless,
  }) {
    var asciiCount = 0;
    var totalBytes = 0;
    var lenMask0 = 0;
    var lenMask1 = 0;
    var hasLong = false;
    var firstLowerMask = 0;
    var firstUpperMask = 0;
    var hasOtherStart = false;
    Map<String, int>? extra;
    for (final entry in merged.entries) {
      final word = entry.key;
      final len = word.length;
      if (len == 0) {
        continue;
      }
      var ascii = len <= 255;
      for (var i = 0; i < len && ascii; i++) {
        if (word.codeUnitAt(i) >= 0x80) {
          ascii = false;
        }
      }
      if (!ascii || totalBytes + len > 0x7FFFFF) {
        (extra ??= <String, int>{})[word] = entry.value;
        continue;
      }
      asciiCount++;
      totalBytes += len;
      if (len <= 30) {
        lenMask0 |= 1 << len;
      } else if (len <= 60) {
        lenMask1 |= 1 << (len - 30);
      } else {
        hasLong = true;
      }
      final c0 = word.codeUnitAt(0);
      if (c0 >= 0x61 && c0 <= 0x7A) {
        firstLowerMask |= 1 << (c0 - 0x61);
      } else if (c0 >= 0x41 && c0 <= 0x5A) {
        firstUpperMask |= 1 << (c0 - 0x41);
      } else {
        hasOtherStart = true;
      }
    }
    var size = 16;
    while (size < asciiCount * 3) {
      size *= 2;
    }
    final bytes = Uint8List(totalBytes);
    final slotMeta = Int32List(size)..fillRange(0, size, -1);
    final slotTag = Int32List(size);
    final mask = size - 1;
    var writeAt = 0;
    for (final entry in merged.entries) {
      final word = entry.key;
      if (extra != null && extra.containsKey(word)) {
        continue;
      }
      final len = word.length;
      if (len == 0) {
        continue;
      }
      final start = writeAt;
      var h = 0;
      for (var i = 0; i < len; i++) {
        final c = word.codeUnitAt(i);
        bytes[writeAt++] = c;
        h = (h * 31 + c) & 0x3FFFFFFF;
      }
      var slot = h & mask;
      while (slotMeta[slot] != -1) {
        slot = (slot + 1) & mask;
      }
      slotMeta[slot] = (start << 8) | len;
      slotTag[slot] = entry.value;
    }
    return WordTable._(
      bytes,
      slotMeta,
      slotTag,
      mask,
      lenMask0,
      lenMask1,
      hasLong,
      firstLowerMask,
      firstUpperMask,
      hasOtherStart,
      caseless,
      extra,
    );
  }

  final Uint8List _bytes;
  final Int32List _slotMeta;
  final Int32List _slotTag;
  final int _mask;
  final int _lenMask0;
  final int _lenMask1;
  final bool _hasLong;
  final int _firstLowerMask;
  final int _firstUpperMask;
  final bool _hasOtherStart;

  /// Whether lookups fold ASCII uppercase letters to lowercase.
  final bool caseless;

  final Map<String, int>? _extra;

  /// Whether this table could possibly contain a word of length [len].
  @pragma('vm:prefer-inline')
  bool _mayHaveLength(int len) {
    if (len <= 0) {
      return false;
    }
    if (len <= 30) {
      return (_lenMask0 & (1 << len)) != 0;
    }
    if (len <= 60) {
      return (_lenMask1 & (1 << (len - 30))) != 0;
    }
    return _hasLong;
  }

  /// Looks up `[from, to)` of [s], returning its tag or `0` if absent.
  ///
  /// Passing a non-negative [precomputedHash] avoids rehashing characters
  /// already scanned.
  @pragma('vm:unsafe:no-bounds-checks')
  int lookupString(String s, int from, int to, [int precomputedHash = -1]) {
    if (from < 0 || to > s.length) {
      throw RangeError.range(from < 0 ? from : to, 0, s.length);
    }
    final len = to - from;
    final extra = _extra;
    if (!_mayHaveLength(len)) {
      if (extra == null) {
        return 0;
      }
      final raw = s.substring(from, to);
      return extra[caseless ? raw.toLowerCase() : raw] ?? 0;
    }
    if (extra == null) {
      final first = s.codeUnitAt(from);
      final c0 = caseless ? foldAscii(first) : first;
      if (c0 >= 0x61 && c0 <= 0x7A) {
        if ((_firstLowerMask & (1 << (c0 - 0x61))) == 0) {
          return 0;
        }
      } else if (c0 >= 0x41 && c0 <= 0x5A) {
        if ((_firstUpperMask & (1 << (c0 - 0x41))) == 0) {
          return 0;
        }
      } else if (!_hasOtherStart) {
        return 0;
      }
    }
    var h = precomputedHash;
    if (caseless) {
      if (h < 0) {
        h = 0;
        for (var i = from; i < to; i++) {
          h = (h * 31 + foldAscii(s.codeUnitAt(i))) & 0x3FFFFFFF;
        }
      }
      var slot = h & _mask;
      while (true) {
        final meta = _slotMeta[slot];
        if (meta == -1) {
          break;
        }
        if ((meta & 0xFF) == len) {
          final off = meta >>> 8;
          var match = true;
          for (var i = 0; i < len; i++) {
            if (foldAscii(s.codeUnitAt(from + i)) != _bytes[off + i]) {
              match = false;
              break;
            }
          }
          if (match) {
            return _slotTag[slot];
          }
        }
        slot = (slot + 1) & _mask;
      }
    } else {
      if (h < 0) {
        h = 0;
        for (var i = from; i < to; i++) {
          h = (h * 31 + s.codeUnitAt(i)) & 0x3FFFFFFF;
        }
      }
      var slot = h & _mask;
      while (true) {
        final meta = _slotMeta[slot];
        if (meta == -1) {
          break;
        }
        if ((meta & 0xFF) == len) {
          final off = meta >>> 8;
          var match = true;
          for (var i = 0; i < len; i++) {
            if (s.codeUnitAt(from + i) != _bytes[off + i]) {
              match = false;
              break;
            }
          }
          if (match) {
            return _slotTag[slot];
          }
        }
        slot = (slot + 1) & _mask;
      }
    }
    if (extra != null) {
      final raw = s.substring(from, to);
      return extra[caseless ? raw.toLowerCase() : raw] ?? 0;
    }
    return 0;
  }

  /// Looks up `[from, to)` of ASCII [bytes], returning its tag or `0` if
  /// absent.
  ///
  /// Passing a non-negative [precomputedHash] avoids rehashing bytes already
  /// scanned.
  @pragma('vm:unsafe:no-bounds-checks')
  int lookupAscii(
    Uint8List bytes,
    int from,
    int to, [
    int precomputedHash = -1,
  ]) {
    if (from < 0 || to > bytes.length) {
      throw RangeError.range(from < 0 ? from : to, 0, bytes.length);
    }
    final len = to - from;
    final extra = _extra;
    if (!_mayHaveLength(len)) {
      if (extra == null) {
        return 0;
      }
      final raw = String.fromCharCodes(bytes, from, to);
      return extra[caseless ? raw.toLowerCase() : raw] ?? 0;
    }
    if (extra == null) {
      final first = bytes[from];
      final c0 = caseless ? foldAscii(first) : first;
      if (c0 >= 0x61 && c0 <= 0x7A) {
        if ((_firstLowerMask & (1 << (c0 - 0x61))) == 0) {
          return 0;
        }
      } else if (c0 >= 0x41 && c0 <= 0x5A) {
        if ((_firstUpperMask & (1 << (c0 - 0x41))) == 0) {
          return 0;
        }
      } else if (!_hasOtherStart) {
        return 0;
      }
    }
    var h = precomputedHash;
    if (caseless) {
      if (h < 0) {
        h = 0;
        for (var i = from; i < to; i++) {
          h = (h * 31 + foldAscii(bytes[i])) & 0x3FFFFFFF;
        }
      }
      var slot = h & _mask;
      while (true) {
        final meta = _slotMeta[slot];
        if (meta == -1) {
          break;
        }
        if ((meta & 0xFF) == len) {
          final off = meta >>> 8;
          var match = true;
          for (var i = 0; i < len; i++) {
            if (foldAscii(bytes[from + i]) != _bytes[off + i]) {
              match = false;
              break;
            }
          }
          if (match) {
            return _slotTag[slot];
          }
        }
        slot = (slot + 1) & _mask;
      }
    } else {
      if (h < 0) {
        h = 0;
        for (var i = from; i < to; i++) {
          h = (h * 31 + bytes[i]) & 0x3FFFFFFF;
        }
      }
      var slot = h & _mask;
      while (true) {
        final meta = _slotMeta[slot];
        if (meta == -1) {
          break;
        }
        if ((meta & 0xFF) == len) {
          final off = meta >>> 8;
          var match = true;
          for (var i = 0; i < len; i++) {
            if (bytes[from + i] != _bytes[off + i]) {
              match = false;
              break;
            }
          }
          if (match) {
            return _slotTag[slot];
          }
        }
        slot = (slot + 1) & _mask;
      }
    }
    if (extra != null) {
      final raw = String.fromCharCodes(bytes, from, to);
      return extra[caseless ? raw.toLowerCase() : raw] ?? 0;
    }
    return 0;
  }

  /// Looks up the whole [word], returning its tag or `0` if absent.
  int lookup(String word) => lookupString(word, 0, word.length);
}

/// An ergonomic set wrapper over [WordTable] for membership checks in place.
final class WordSet {
  /// Creates a set containing [words].
  factory WordSet(Iterable<String> words, {bool caseless = false}) =>
      WordSet._(WordTable.set(words, caseless: caseless));

  /// Creates a set from space-separated [text].
  factory WordSet.split(String text, {bool caseless = false}) =>
      WordSet._(WordTable.split(text, caseless: caseless));

  WordSet._(this.table);

  /// Backing byte-table storing all words.
  final WordTable table;

  /// Whether `[from, to)` of [s] is present in this set.
  @pragma('vm:prefer-inline')
  bool has(String s, int from, int to, [int precomputedHash = -1]) =>
      table.lookupString(s, from, to, precomputedHash) != 0;

  /// Whether `[from, to)` of ASCII [bytes] is present in this set.
  @pragma('vm:prefer-inline')
  bool hasAscii(
    Uint8List bytes,
    int from,
    int to, [
    int precomputedHash = -1,
  ]) => table.lookupAscii(bytes, from, to, precomputedHash) != 0;

  /// Whether [word] is present in this set.
  bool contains(String word) => table.lookup(word) != 0;
}
