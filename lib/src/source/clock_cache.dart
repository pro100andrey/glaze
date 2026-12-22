/// Fixed-size, allocation-free Clock replacement cache for materialized line
/// strings: [ClockLineCache].
library;

import 'dart:typed_data';

/// A 4-way set-associative Clock cache mapping non-negative line indices to
/// materialized [String] values.
///
/// Hits, misses, and evictions perform zero heap allocations and never trigger
/// hash-table tombstones or rehashing.
final class ClockLineCache {
  /// Creates a cache holding at least 4 and at most [capacity] entries,
  /// rounded up to the next multiple of 4 with a power-of-two set count.
  factory ClockLineCache(int capacity) {
    final targetSets = capacity <= 4 ? 1 : (capacity + 3) ~/ 4;
    var sets = 1;
    while (sets < targetSets) {
      sets *= 2;
    }
    final slots = sets * _ways;
    return ClockLineCache._(
      sets - 1,
      Int32List(slots)..fillRange(0, slots, -1),
      List<String?>.filled(slots, null),
      Uint8List(slots),
      Uint8List(sets),
    );
  }

  ClockLineCache._(
    this._setMask,
    this._keys,
    this._values,
    this._refBits,
    this._hands,
  );

  static const _ways = 4;

  final int _setMask;
  final Int32List _keys;
  final List<String?> _values;
  final Uint8List _refBits;
  final Uint8List _hands;

  /// Total number of slots in this cache.
  int get capacity => _keys.length;

  /// Computes the set index for [key] using JS-safe multiplication.
  @pragma('vm:prefer-inline')
  int _setOf(int key) => (((key & 0xFFFFFF) * 2654435) & 0x3FFFFFFF) & _setMask;

  /// Returns the cached string for [key] and marks it recently used, or `null`.
  String? get(int key) {
    final base = _setOf(key) * _ways;
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (_keys[slot] == key) {
        _refBits[slot] = 1;
        return _values[slot];
      }
    }
    return null;
  }

  /// Returns the cached string for [key] without touching its reference bit,
  /// or `null`.
  String? peek(int key) {
    final base = _setOf(key) * _ways;
    for (var w = 0; w < _ways; w++) {
      final slot = base + w;
      if (_keys[slot] == key) {
        return _values[slot];
      }
    }
    return null;
  }

  /// Inserts or updates [key] -> [value], evicting a cold slot in the same set
  /// via the Clock hand when all ways are occupied.
  void put(int key, String value) {
    final set = _setOf(key);
    final base = set * _ways;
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

  /// Removes [key] from the cache if present.
  void remove(int key) {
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
    _keys.fillRange(0, _keys.length, -1);
    _values.fillRange(0, _values.length, null);
    _refBits.fillRange(0, _refBits.length, 0);
    _hands.fillRange(0, _hands.length, 0);
  }
}
