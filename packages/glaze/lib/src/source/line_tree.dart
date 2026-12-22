/// B-tree of line lengths holding checkpoint slots on its leaves: [LineTree].
library;

import 'dart:typed_data';

import 'checkpoints.dart';

/// Stores line lengths in leaves of [leafMin]..[leafMax] lines with per-leaf
/// checkpoint state slots so edits remain O(log N) regardless of document size.
final class LineTree {
  /// Builds a tree over [lengths] (excluding line breaks) with [slots]
  /// checkpoint slots per leaf.
  LineTree(Int32List lengths, this.slots) {
    _root = _build(lengths);
  }

  /// Minimum lines in a non-root leaf.
  static const leafMin = 32;

  /// Maximum lines in any leaf.
  static const leafMax = 64;

  /// Maximum children in an internal node.
  static const fanOut = 16;

  /// Number of checkpoint slots stored on each leaf.
  int slots;

  late _Node _root;

  /// Nodes visited since the last [resetTouched].
  var nodesTouched = 0;

  /// Resets [nodesTouched] to zero.
  void resetTouched() => nodesTouched = 0;

  /// Total line count.
  int get lineCount => _root.lines;

  /// Total document length in UTF-16 code units including `\n` breaks.
  int get length => _root.chars - 1;

  /// Total leaf count.
  int get leafCount => _root.leaves;

  var _line = 0;
  var _char = 0;
  var _leaf = 0;
  _Leaf? _hotLeaf;
  var _hotLine = 0;
  var _hotChar = 0;
  var _hotLeafIndex = 0;

  _Node _build(Int32List lengths) {
    final count = lengths.length;
    final leaves = <_Node>[];
    final n = (count + leafMax - 1) ~/ leafMax;
    var at = 0;
    for (var i = 0; i < n; i++) {
      final size = count ~/ n + (i < count % n ? 1 : 0);
      leaves.add(
        _Leaf(
          Int32List.sublistView(lengths, at, at + size),
          _fresh(i == 0 ? 0 : -1),
        ),
      );
      at += size;
    }
    return _top(leaves);
  }

  Int32List _fresh(int state) => Int32List(slots)..fillRange(0, slots, state);

  _Node _top(List<_Node> nodes) {
    var level = nodes;
    while (level.length > 1) {
      level = _pack(level);
    }
    return level.single;
  }

  List<_Node> _pack(List<_Node> kids) {
    if (kids.length <= 1) {
      return kids;
    }
    final n = (kids.length + fanOut - 1) ~/ fanOut;
    final out = <_Node>[];
    var at = 0;
    for (var i = 0; i < n; i++) {
      final size = kids.length ~/ n + (i < kids.length % n ? 1 : 0);
      out.add(_Inner(kids.sublist(at, at + size)));
      at += size;
    }
    return out;
  }

  /// Length of [line] excluding its line break.
  int lineLength(int line) {
    final leaf = _byLine(line);
    return leaf.lengths[line - _line];
  }

  /// Inclusive start offset of [line].
  int lineStart(int line) {
    final leaf = _byLine(line);
    var at = _char;
    for (var i = 0, j = line - _line; i < j; i++) {
      at += leaf.lengths[i] + 1;
    }
    return at;
  }

  /// Inclusive start offset of [line], recording its raw length in
  /// [lineLengthOf].
  int lineStartAndLength(int line) {
    final leaf = _byLine(line);
    var at = _char;
    final offset = line - _line;
    for (var i = 0; i < offset; i++) {
      at += leaf.lengths[i] + 1;
    }
    lineLengthOf = leaf.lengths[offset];
    return at;
  }

  /// Returns the line containing [offset] and updates [lineStarted] and
  /// [lineLengthOf].
  int lineAt(int offset) {
    var node = _root;
    var line = 0;
    var char = 0;
    while (node is _Inner) {
      nodesTouched++;
      _Node? found;
      final kids = node.kids;
      for (var k = 0; k < kids.length; k++) {
        final kid = kids[k];
        if (offset < char + kid.chars) {
          found = kid;
          break;
        }
        line += kid.lines;
        char += kid.chars;
      }
      node = found ?? kids.last;
    }
    nodesTouched++;
    final leaf = node as _Leaf;
    var i = 0;
    while (i < leaf.lengths.length - 1 &&
        offset >= char + leaf.lengths[i] + 1) {
      char += leaf.lengths[i] + 1;
      i++;
    }
    lineStarted = char;
    lineLengthOf = leaf.lengths[i];
    return line + i;
  }

  /// Start offset of the line matched by the most recent [lineAt].
  var lineStarted = 0;

  /// Length of the line matched by the most recent [lineAt].
  var lineLengthOf = 0;

  _Leaf _byLine(int line) {
    final hot = _hotLeaf;
    if (hot != null && line >= _hotLine && line < _hotLine + hot.lines) {
      _line = _hotLine;
      _char = _hotChar;
      _leaf = _hotLeafIndex;
      return hot;
    }
    var node = _root;
    var base = 0;
    var char = 0;
    var leaves = 0;
    while (node is _Inner) {
      nodesTouched++;
      _Node? found;
      final kids = node.kids;
      for (var k = 0; k < kids.length; k++) {
        final kid = kids[k];
        if (line < base + kid.lines) {
          found = kid;
          break;
        }
        base += kid.lines;
        char += kid.chars;
        leaves += kid.leaves;
      }
      node = found ?? kids.last;
    }
    nodesTouched++;
    _line = base;
    _char = char;
    _leaf = leaves;
    final result = node as _Leaf;
    _hotLeaf = result;
    _hotLine = base;
    _hotChar = char;
    _hotLeafIndex = leaves;
    return result;
  }

  _Leaf _byIndex(int index) {
    var node = _root;
    var base = 0;
    var char = 0;
    var leaves = 0;
    while (node is _Inner) {
      nodesTouched++;
      _Node? found;
      final kids = node.kids;
      for (var k = 0; k < kids.length; k++) {
        final kid = kids[k];
        if (index < leaves + kid.leaves) {
          found = kid;
          break;
        }
        base += kid.lines;
        char += kid.chars;
        leaves += kid.leaves;
      }
      node = found ?? kids.last;
    }
    nodesTouched++;
    _line = base;
    _char = char;
    _leaf = leaves;
    return node as _Leaf;
  }

  /// First line index of leaf [index].
  int leafLine(int index) {
    _byIndex(index);
    return _line;
  }

  /// Leaf index containing [line].
  int leafOf(int line) {
    _byLine(line);
    return _leaf;
  }

  /// State id stored in [slot] of leaf [index].
  int state(int index, int slot) => _byIndex(index).states[slot];

  /// Sets [state] in [slot] of leaf [index].
  void setState(int index, int slot, int state) {
    _byIndex(index).states[slot] = state;
  }

  /// Allocates or reuses a checkpoint slot across all leaves.
  int addSlot([int? reuse]) {
    final slot = reuse ?? slots++;
    void each(_Node node, {required bool first}) {
      if (node is _Inner) {
        for (var i = 0; i < node.kids.length; i++) {
          each(node.kids[i], first: first && i == 0);
        }
        return;
      }
      final leaf = node as _Leaf;
      if (leaf.states.length < slots) {
        leaf.states = Int32List(slots)
          ..fillRange(0, slots, -1)
          ..setRange(0, leaf.states.length, leaf.states);
      }
      leaf.states[slot] = first ? 0 : -1;
    }

    each(_root, first: true);
    return slot;
  }

  /// Updates the length of a single existing [line] in place with zero heap
  /// allocations and preserves the hot-leaf cursor.
  LeafSplice updateLineLength(int line, int newLength) {
    final leaf = _byLine(line);
    final offset = line - _line;
    final oldLength = leaf.lengths[offset];
    final delta = newLength - oldLength;
    if (delta == 0) {
      return LeafSplice(_leaf, 1, 1);
    }
    leaf.lengths[offset] = newLength;
    var node = _root;
    var base = 0;
    while (node is _Inner) {
      nodesTouched++;
      node.chars += delta;
      _Node? found;
      final kids = node.kids;
      for (var k = 0; k < kids.length; k++) {
        final kid = kids[k];
        if (line < base + kid.lines) {
          found = kid;
          break;
        }
        base += kid.lines;
      }
      node = found ?? kids.last;
    }
    nodesTouched++;
    node.chars += delta;
    return LeafSplice(_leaf, 1, 1);
  }

  /// Replaces lines `[start, end)` with lines of [lengths], returning the leaf
  /// splice descriptor.
  LeafSplice replace(int start, int end, Int32List lengths) {
    final first = _byLine(start);
    var ia = _leaf;
    var ib = ia;
    var run = <_Leaf>[first];
    var runLine = _line;
    var runEnd = _line + first.lengths.length;
    if (end > runEnd) {
      ib = leafOf(end - 1);
      run = [];
      _collect(_root, ia, ib, run);
      runEnd = _line + run.last.lengths.length;
    }
    var total = runEnd - runLine - (end - start) + lengths.length;
    if (total < leafMin) {
      if (ib + 1 < leafCount) {
        final next = _byIndex(ib + 1);
        run.add(next);
        ib++;
        total += next.lengths.length;
      } else if (ia > 0) {
        final before = _byIndex(ia - 1);
        run.insert(0, before);
        ia--;
        runLine -= before.lengths.length;
        total += before.lengths.length;
      }
    }
    final merged = Int32List(total);
    var at = 0;
    var line = runLine;
    for (final leaf in run) {
      for (final length in leaf.lengths) {
        if (line < start || line >= end) {
          merged[at++] = length;
        } else if (line == start) {
          merged.setRange(at, at + lengths.length, lengths);
          at += lengths.length;
        }
        line++;
      }
    }
    final n = (total + leafMax - 1) ~/ leafMax;
    final made = <_Leaf>[];
    at = 0;
    for (var i = 0; i < n; i++) {
      final size = total ~/ n + (i < total % n ? 1 : 0);
      made.add(
        _Leaf(
          Int32List.sublistView(merged, at, at + size),
          i == 0 ? Int32List.fromList(run.first.states) : _fresh(-1),
        ),
      );
      at += size;
    }
    _root = _top(_replaceRun(_root, ia, ib, made));
    _hotLeaf = null;
    return LeafSplice(ia, run.length, n);
  }

  void _collect(_Node node, int a, int b, List<_Leaf> out) {
    nodesTouched++;
    if (node is _Leaf) {
      out.add(node);
      return;
    }
    var off = 0;
    for (final kid in (node as _Inner).kids) {
      final end = off + kid.leaves;
      if (end > a && off <= b) {
        _collect(kid, a > off ? a - off : 0, b - off, out);
      }
      off = end;
      if (off > b) {
        break;
      }
    }
  }

  List<_Node> _replaceRun(_Node node, int a, int b, List<_Leaf> news) {
    nodesTouched++;
    if (node is _Leaf) {
      return news;
    }
    final out = <_Node>[];
    var placed = false;
    var off = 0;
    for (final kid in (node as _Inner).kids) {
      final end = off + kid.leaves;
      if (end <= a || off > b) {
        out.add(kid);
      } else if (a <= off && b >= end - 1) {
        if (!placed) {
          out.addAll(news);
          placed = true;
        }
      } else {
        out.addAll(
          _replaceRun(
            kid,
            a > off ? a - off : 0,
            b < end - 1 ? b - off : kid.leaves - 1,
            placed ? const [] : news,
          ),
        );
        placed = true;
      }
      off = end;
    }
    return _pack(out);
  }

  /// Validates tree counts, leaf sizes, and checkpoint slot counts.
  void check() {
    void each(_Node node) {
      if (node is _Leaf) {
        final n = node.lengths.length;
        if (n < 1 || n > leafMax) {
          throw StateError('a leaf of $n lines');
        }
        var chars = n;
        for (final length in node.lengths) {
          chars += length;
        }
        if (node.lines != n || node.chars != chars || node.leaves != 1) {
          throw StateError('a leaf with wrong counts');
        }
        if (node.states.length != slots) {
          throw StateError('a leaf with ${node.states.length} of $slots slots');
        }
        return;
      }
      final inner = node as _Inner;
      var lines = 0;
      var chars = 0;
      var leaves = 0;
      if (inner.kids.isEmpty || inner.kids.length > fanOut) {
        throw StateError('a node of ${inner.kids.length} children');
      }
      for (final kid in inner.kids) {
        each(kid);
        lines += kid.lines;
        chars += kid.chars;
        leaves += kid.leaves;
      }
      if (inner.lines != lines ||
          inner.chars != chars ||
          inner.leaves != leaves) {
        throw StateError('a node with wrong counts');
      }
    }

    each(_root);
  }

  /// Height of the tree (`1` for a single leaf).
  int get height {
    var n = 1;
    var node = _root;
    while (node is _Inner) {
      n++;
      node = node.kids.first;
    }
    return n;
  }
}

sealed class _Node {
  var lines = 0;
  var chars = 0;
  var leaves = 0;
}

final class _Leaf extends _Node {
  _Leaf(this.lengths, this.states) {
    lines = lengths.length;
    var sum = lines;
    for (final length in lengths) {
      sum += length;
    }
    chars = sum;
    leaves = 1;
  }

  final Int32List lengths;
  Int32List states;
}

final class _Inner extends _Node {
  _Inner(this.kids) {
    for (final kid in kids) {
      lines += kid.lines;
      chars += kid.chars;
      leaves += kid.leaves;
    }
  }

  final List<_Node> kids;
}
