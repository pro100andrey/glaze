/// Hash-consed lexer state table using 30-bit arithmetic portable to VM, AOT,
/// Wasm, and JavaScript.
library;

import 'dart:typed_data';

/// An interned lexer state handle within a [StateTable].
///
/// Two states from the same table are equal if and only if their integer ids
/// match, regardless of how deeply their frames or embedded guests nest.
extension type const StateId(int id) {
  /// The initial empty state (nothing open).
  static const root = StateId(0);

  /// Whether this handle represents the [root] state.
  bool get isRoot => id == 0;
}

/// One immutable frame inside a [StateTable].
///
/// Frames are created exclusively through [StateTable.node], so equal frames
/// within the same table share identity and [id].
final class LexStateNode {
  LexStateNode._(
    this.lang,
    this.mode,
    this.flags,
    this.text,
    this.parent,
    this.inner,
    this.depth,
    this._hash,
    this._table,
  );

  /// Embedded language id (+1) as registered in the scanner's registry; `0`
  /// when this frame embeds no language.
  final int lang;

  /// Lexer-defined mode identifier for this frame.
  final int mode;

  /// Lexer-defined numeric flags or counter for this frame.
  final int flags;

  /// Optional delimiter text, such as a heredoc label or raw string terminator.
  final String text;

  /// Enclosing frame returned to when this frame ends, or `null` at bottom.
  final LexStateNode? parent;

  /// Nested guest lexer state for embedded-language frames, or `null`.
  final LexStateNode? inner;

  /// Maximum nesting depth through [parent] and [inner], capped at
  /// [StateTable.maxDepth].
  final int depth;

  final int _hash;
  final StateTable _table;
  LexStateNode? _next;

  /// Returns the interned frame identical to this one except for [flags].
  LexStateNode withFlags(int flags) => flags == this.flags
      ? this
      : _table.node(
          mode,
          flags: flags,
          text: text,
          parent: parent,
          inner: inner,
          lang: lang,
        );

  /// Returns the interned frame identical to this one except for [inner] and,
  /// when provided, [flags].
  LexStateNode withInner(LexStateNode? inner, {int? flags}) {
    final nextFlags = flags ?? this.flags;
    // A guest usually ends a line in the state it started in.
    if (identical(inner, this.inner) && nextFlags == this.flags) {
      return this;
    }
    return _table.node(
      mode,
      flags: nextFlags,
      text: text,
      parent: parent,
      inner: inner,
      lang: lang,
    );
  }

  /// Numeric identifier of this frame in its owning [StateTable].
  int get id => _id;
  var _id = 0;

  @override
  String toString() =>
      'LexStateNode($mode, flags: $flags, text: $text, parent: $parent)';
}

/// Interning table for [LexStateNode] frames of one source.
///
/// Simple rootless frames (`mode` in `0..7`, `flags` in `0..15`, no text, no
/// embedded language) resolve through a 128-entry [Int32List] fast table in a
/// single array load without hashing. Remaining frames use a power-of-two
/// intrusive bucket array with 30-bit JS-safe hashes.
final class StateTable {
  /// Creates an empty state table containing only [StateId.root].
  StateTable();

  /// Maximum permitted stack depth across parent and inner chains.
  static const maxDepth = 64;

  /// Smallest node count after which the owner should run [collect].
  ///
  /// Raised after a collection that leaves many nodes alive, so a source that
  /// really has that many states is not collected again at every step.
  static const collectAt = 65536;

  static const _fastModes = 8;
  static const _fastFlags = 16;

  final List<LexStateNode?> _nodes = [null];
  final _fast = Int32List(_fastModes * _fastFlags);
  var _buckets = List<LexStateNode?>.filled(64, null);
  var _bucketMask = 63;
  int _collectAt = collectAt;

  /// Total number of interned states including [StateId.root].
  int get length => _nodes.length;

  /// Whether this table has grown enough since the last [collect] to be worth
  /// another one.
  bool get wantsCollect => _nodes.length > _collectAt;

  /// Returns the frame for [id], or `null` for [StateId.root].
  @pragma('vm:prefer-inline')
  LexStateNode? operator [](StateId id) => _nodes[id.id];

  /// Returns the [StateId] of [node], or [StateId.root] for `null`.
  @pragma('vm:prefer-inline')
  StateId idOf(LexStateNode? node) => StateId(node?._id ?? 0);

  /// Interns a frame with the given fields.
  ///
  /// When [parent] is already at [maxDepth], returns [parent] unchanged so
  /// pathological nesting cannot exhaust memory.
  LexStateNode node(
    int mode, {
    int flags = 0,
    String text = '',
    LexStateNode? parent,
    LexStateNode? inner,
    int lang = 0,
  }) {
    if (parent != null && parent.depth >= maxDepth) {
      return parent;
    }
    final guest = inner != null && inner.depth >= maxDepth ? null : inner;
    final isFast =
        parent == null &&
        guest == null &&
        lang == 0 &&
        text.isEmpty &&
        mode >= 0 &&
        mode < _fastModes &&
        flags >= 0 &&
        flags < _fastFlags;
    if (isFast) {
      final cachedId = _fast[(mode << 4) | flags];
      if (cachedId != 0) {
        return _nodes[cachedId]!;
      }
    }
    // Strictly 30-bit JS-safe hash mixing (31 * 0x3FFFFFFF < 2^35 << 2^53).
    var hash = mode & 0x3FFFFFFF;
    hash = (hash * 31 + (flags & 0x3FFFFFFF)) & 0x3FFFFFFF;
    hash = (hash * 31 + (lang & 0x3FFFFFFF)) & 0x3FFFFFFF;
    hash = (hash * 31 + (text.hashCode & 0x3FFFFFFF)) & 0x3FFFFFFF;
    hash = (hash * 31 + (parent?._hash ?? 0)) & 0x3FFFFFFF;
    hash = (hash * 31 + (guest?._hash ?? 0)) & 0x3FFFFFFF;
    // Flags may differ in their upper bits only, and slots are the lower ones.
    hash ^= hash >>> 15;
    hash ^= hash >>> 7;
    final slot = hash & _bucketMask;
    for (var n = _buckets[slot]; n != null; n = n._next) {
      if (n.mode == mode &&
          n.flags == flags &&
          n.lang == lang &&
          identical(n.parent, parent) &&
          identical(n.inner, guest) &&
          n.text == text) {
        return n;
      }
    }
    if (_nodes.length > _buckets.length) {
      _growBuckets();
    }
    final newSlot = hash & _bucketMask;
    final made =
        LexStateNode._(
            lang,
            mode,
            flags,
            text,
            parent,
            guest,
            1 + _deeper(parent, guest),
            hash,
            this,
          )
          .._next = _buckets[newSlot]
          .._id = _nodes.length;
    _buckets[newSlot] = made;
    _nodes.add(made);
    if (isFast) {
      _fast[(mode << 4) | flags] = made._id;
    }
    return made;
  }

  void _growBuckets() {
    final nextSize = _buckets.length * 2;
    final nextMask = nextSize - 1;
    final next = List<LexStateNode?>.filled(nextSize, null);
    for (var i = 1; i < _nodes.length; i++) {
      final n = _nodes[i]!;
      final slot = n._hash & nextMask;
      n._next = next[slot];
      next[slot] = n;
    }
    _buckets = next;
    _bucketMask = nextMask;
  }

  static int _deeper(LexStateNode? parent, LexStateNode? inner) {
    final p = parent?.depth ?? 0;
    final i = inner?.depth ?? 0;
    return p > i ? p : i;
  }

  /// Interns a single rootless frame and returns its [StateId].
  StateId state(int mode, {int flags = 0, String text = ''}) =>
      idOf(node(mode, flags: flags, text: text));

  /// Collects nodes unreachable from [roots], compacts remaining nodes, and
  /// rewrites non-negative entries of [roots] to their new ids.
  void collect(List<int> roots) {
    final live = <LexStateNode>{};
    final pending = <LexStateNode>[];
    for (final r in roots) {
      if (r > 0) {
        final node = _nodes[r];
        if (node != null) {
          pending.add(node);
        }
      }
    }
    while (pending.isNotEmpty) {
      final n = pending.removeLast();
      if (!live.add(n)) {
        continue;
      }
      if (n.parent != null) {
        pending.add(n.parent!);
      }
      if (n.inner != null) {
        pending.add(n.inner!);
      }
    }
    final old = List<LexStateNode?>.of(_nodes);
    final byOld = Int32List(old.length);
    _nodes
      ..clear()
      ..add(null);
    _fast.fillRange(0, _fast.length, 0);
    var size = 64;
    while (size < live.length) {
      size *= 2;
    }
    _buckets = List<LexStateNode?>.filled(size, null);
    _bucketMask = size - 1;
    // Ascending old order ensures parents are assigned before children.
    for (var i = 1; i < old.length; i++) {
      final n = old[i];
      if (n == null || !live.contains(n)) {
        continue;
      }
      final newId = _nodes.length;
      byOld[n._id] = newId;
      n._id = newId;
      final slot = n._hash & _bucketMask;
      n._next = _buckets[slot];
      _buckets[slot] = n;
      _nodes.add(n);
      if (n.parent == null &&
          n.inner == null &&
          n.lang == 0 &&
          n.text.isEmpty &&
          n.mode >= 0 &&
          n.mode < _fastModes &&
          n.flags >= 0 &&
          n.flags < _fastFlags) {
        _fast[(n.mode << 4) | n.flags] = newId;
      }
    }
    for (var i = 0; i < roots.length; i++) {
      final r = roots[i];
      if (r >= 0) {
        roots[i] = byOld[r];
      }
    }
    final next = _nodes.length * 2;
    _collectAt = next > collectAt ? next : collectAt;
  }
}
