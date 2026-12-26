/// Fixed-size, allocation-free Clock replacement cache for materialized line
/// strings: [ClockLineCache].
library;

import 'dart:typed_data';

/// A 4-way set-associative Clock cache mapping non-negative line indices to
/// materialized [String] values.
///
/// Backing arrays are allocated lazily on the first [put] and double up to
/// [capacity] only when a set fills. Once full, hits, misses, and evictions
/// perform zero heap allocations and never trigger hash-table tombstones or
/// rehashing.
final class ClockLineCache {
  /// Creates a cache holding at least 4 and at most [capacity] entries,
  /// rounded up to the next multiple of 4 with a power-of-two set count.
  factory ClockLineCache(int capacity) {
    final targetSets = capacity <= 4 ? 1 : (capacity + 3) ~/ 4;
    var maxSets = 1;
    while (maxSets < targetSets) {
      maxSets *= 2;
    }
    return ClockLineCache._(maxSets);
  }

  ClockLineCache._(this._maxSets);

  static const _ways = 4;
  static const _initialSets = 4;
  static final _emptyKeys = Int32List(0);
  static final _emptyBytes = Uint8List(0);

  final int _maxSets;
  var _sets = 0;
  var _setMask = 0;
  Int32List _keys = _emptyKeys;
  List<String?> _values = const [];
  Uint8List _refBits = _emptyBytes;
  Uint8List _hands = _emptyBytes;

  /// Maximum number of slots in this cache.
  int get capacity => _maxSets * _ways;

  /// Estimated live bytes retained by the cache's backing arrays.
  int get retainedBytes =>
      _keys.lengthInBytes +
      _values.length * 8 +
      _refBits.lengthInBytes +
      _hands.lengthInBytes;

  /// Computes the set index for [key] using JS-safe multiplication.
  @pragma('vm:prefer-inline')
  int _setOf(int key) => (((key & 0xFFFFFF) * 2654435) & 0x3FFFFFFF) & _setMask;

  /// Returns the cached string for [key] and marks it recently used, or `null`.
  String? get(int key) {
    if (_sets == 0) {
      return null;
    }
    final keys = _keys;
    final base = _setOf(key) * _ways;
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (keys[slot] == key) {
        _refBits[slot] = 1;
        return _values[slot];
      }
    }
    return null;
  }

  /// Returns the cached string for [key] without touching its reference bit,
  /// or `null`.
  String? peek(int key) {
    if (_sets == 0) {
      return null;
    }
    final keys = _keys;
    final base = _setOf(key) * _ways;
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (keys[slot] == key) {
        return _values[slot];
      }
    }
    return null;
  }

  /// Inserts or updates [key] -> [value], growing lazily up to [capacity]
  /// before evicting a cold slot in the same set via the Clock hand.
  void put(int key, String value) {
    if (_sets == 0) {
      _allocate(_maxSets < _initialSets ? _maxSets : _initialSets);
    }
    var set = _setOf(key);
    var base = set * _ways;
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (_keys[slot] == key) {
        _values[slot] = value;
        _refBits[slot] = 1;
        return;
      }
    }
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (_keys[slot] == -1) {
        _keys[slot] = key;
        _values[slot] = value;
        _refBits[slot] = 1;
        return;
      }
    }
    if (_sets < _maxSets) {
      _grow();
      set = _setOf(key);
      base = set * _ways;
      for (var w = 0; w < _ways; w++) {
        final slot = base + w;
        if (_keys[slot] == -1) {
          _keys[slot] = key;
          _values[slot] = value;
          _refBits[slot] = 1;
          return;
        }
      }
    }
    var hand = _hands[set];
    while (true) {
      final slot = base + hand;
      if (_refBits[slot] == 0) {
        _keys[slot] = key;
        _values[slot] = value;
        _refBits[slot] = 1;
        _hands[set] = (hand + 1) & (_ways - 1);
        return;
      }
      _refBits[slot] = 0;
      hand = (hand + 1) & (_ways - 1);
    }
  }

  @pragma('vm:never-inline')
  void _allocate(int sets) {
    final slots = sets * _ways;
    _sets = sets;
    _setMask = sets - 1;
    _keys = Int32List(slots)..fillRange(0, slots, -1);
    _values = List<String?>.filled(slots, null);
    _refBits = Uint8List(slots);
    _hands = Uint8List(sets);
  }

  @pragma('vm:never-inline')
  void _grow() {
    final oldKeys = _keys;
    final oldValues = _values;
    final oldRefBits = _refBits;
    final nextSets = _sets * 2 < _maxSets ? _sets * 2 : _maxSets;
    final slots = nextSets * _ways;
    final nextMask = nextSets - 1;
    final nextKeys = Int32List(slots)..fillRange(0, slots, -1);
    final nextValues = List<String?>.filled(slots, null);
    final nextRefBits = Uint8List(slots);
    for (var i = 0; i < oldKeys.length; i++) {
      final key = oldKeys[i];
      if (key < 0) {
        continue;
      }
      final base =
          ((((key & 0xFFFFFF) * 2654435) & 0x3FFFFFFF) & nextMask) * _ways;
      for (var w = 0; w < _ways; w++) {
        final slot = base + w;
        if (nextKeys[slot] == -1) {
          nextKeys[slot] = key;
          nextValues[slot] = oldValues[i];
          nextRefBits[slot] = oldRefBits[i];
          break;
        }
      }
    }
    _sets = nextSets;
    _setMask = nextMask;
    _keys = nextKeys;
    _values = nextValues;
    _refBits = nextRefBits;
    _hands = Uint8List(nextSets);
  }

  /// Removes [key] from the cache if present.
  void remove(int key) {
    if (_sets == 0) {
      return;
    }
    final base = _setOf(key) * _ways;
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (_keys[slot] == key) {
        _keys[slot] = -1;
        _values[slot] = null;
        _refBits[slot] = 0;
        return;
      }
    }
  }

  /// Surgically invalidates entries affected by replacing lines `[start, end)`
  /// with [added] lines, keeping untouched lines cached.
  void invalidateEdit(int start, int end, int added) {
    if (_sets == 0) {
      return;
    }
    final removed = end - start;
    if (added == removed) {
      if (removed <= 32) {
        for (var line = start; line < end; line++) {
          remove(line);
        }
        return;
      }
      for (var i = 0; i < _keys.length; i++) {
        final k = _keys[i];
        if (k >= start && k < end) {
          _keys[i] = -1;
          _values[i] = null;
          _refBits[i] = 0;
        }
      }
      return;
    }
    for (var i = 0; i < _keys.length; i++) {
      if (_keys[i] >= start) {
        _keys[i] = -1;
        _values[i] = null;
        _refBits[i] = 0;
      }
    }
  }

  /// Drops all cached entries without reallocating backing buffers.
  void clear() {
    if (_sets == 0) {
      return;
    }
    _keys.fillRange(0, _keys.length, -1);
    _values.fillRange(0, _values.length, null);
    _refBits.fillRange(0, _refBits.length, 0);
    _hands.fillRange(0, _hands.length, 0);
  }
}
