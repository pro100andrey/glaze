/// Mutable source document backed by a [PieceTable] and [LineTree]:
/// [EditableSourceDocument].
library;

import 'dart:typed_data';

import '../kernel/scanner.dart';
import 'checkpoints.dart';
import 'clock_cache.dart';
import 'line_index.dart';
import 'line_source.dart';
import 'line_tree.dart';
import 'piece_table.dart';

/// Editable source text supporting O(log N) line edits and per-leaf
/// checkpoint storage with a fixed-size [ClockLineCache].
final class EditableSourceDocument implements LineSource {
  /// Creates an editable document initialized with [text].
  EditableSourceDocument([String text = '']) : this._(text, _lengthsOf(text));

  EditableSourceDocument._(String text, Int32List lengths)
    : _table = PieceTable(text),
      _tree = LineTree(lengths, 0);

  /// Capacity of the materialized line string cache.
  static const cacheLines = 1024;

  final PieceTable _table;
  final LineTree _tree;
  final _cache = ClockLineCache(cacheLines);
  final _listeners = <void Function(LineEdit)>[];
  final _freeSlots = <int>[];
  final _singleLen = Int32List(1);
  var _version = 0;
  var _nodes = 0;
  var _made = 0;

  static Int32List _lengthsOf(String text) {
    var lines = 1;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0A) {
        lines++;
      }
    }
    final lengths = Int32List(lines);
    var line = 0;
    var from = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x0A) {
        lengths[line++] = i - from;
        from = i + 1;
      }
    }
    lengths[line] = text.length - from;
    return lengths;
  }

  /// Number of edits applied so far.
  int get version => _version;

  /// Number of tree nodes touched by the most recent edit.
  int get lastEditNodes => _nodes;

  /// Number of line strings materialized so far.
  int get linesMade => _made;

  /// Height of the underlying [LineTree].
  int get treeHeight => _tree.height;

  /// Number of leaves in the underlying [LineTree].
  int get leafCount => _tree.leafCount;

  /// Number of pieces in the underlying [PieceTable].
  int get pieceCount => _table.pieceCount;

  /// Total document length in UTF-16 code units.
  int get length => _table.length;

  /// Full document text.
  String get text => _table.substring(0, _table.length);

  /// Returns substring `[start, end)`.
  String substring(int start, int end) => _table.substring(start, end);

  @override
  int get lineCount => _tree.lineCount;

  /// Inclusive start offset of [line].
  int lineStart(int line) {
    RangeError.checkValidIndex(line, this, 'line', lineCount);
    return _tree.lineStart(line);
  }

  /// Returns the line containing [offset].
  int lineAt(int offset) {
    RangeError.checkValueInInterval(offset, 0, length, 'offset');
    return _tree.lineAt(offset);
  }

  @override
  void feedScanner(TokenScanner scanner, int index, {bool first = false}) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final kept = _cache.peek(index);
    if (kept != null) {
      scanner.reset(kept, first: first);
      return;
    }
    final start = _tree.lineStartAndLength(index);
    final rawEnd = start + _tree.lineLengthOf;
    if (_table.feedScannerLine(scanner, start, rawEnd, first: first)) {
      _made++;
    }
  }

  @override
  String line(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final kept = _cache.get(index);
    if (kept != null) {
      return kept;
    }
    final made = _make(index);
    _cache.put(index, made);
    return made;
  }

  @override
  String readLine(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    return _cache.peek(index) ?? _make(index);
  }

  String _make(int index) {
    final start = _tree.lineStartAndLength(index);
    var end = start + _tree.lineLengthOf;
    if (end > start && _table.codeUnitAt(end - 1) == 0x0D) {
      end--;
    }
    _made++;
    return _table.substring(start, end);
  }

  @override
  int lineLength(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final start = _tree.lineStartAndLength(index);
    final raw = _tree.lineLengthOf;
    if (raw > 0 && _table.codeUnitAt(start + raw - 1) == 0x0D) {
      return raw - 1;
    }
    return raw;
  }

  @override
  int codeUnitAt(int index, int offset) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final kept = _cache.peek(index);
    if (kept != null) {
      RangeError.checkValidIndex(offset, this, 'offset', kept.length);
      return kept.codeUnitAt(offset);
    }
    final start = _tree.lineStartAndLength(index);
    var len = _tree.lineLengthOf;
    if (len > 0 && _table.codeUnitAt(start + len - 1) == 0x0D) {
      len--;
    }
    RangeError.checkValidIndex(offset, this, 'offset', len);
    return _table.codeUnitAt(start + offset);
  }

  /// Offset on line [index] of the first code unit at or after [from] whose
  /// entry in [table] is not zero, or `-1`.
  ///
  /// Units past the end of [table] never match. Reads each piece of the line in
  /// one loop instead of looking up every unit.
  int indexOfAny(int index, Uint8List table, [int from = 0]) {
    final length = lineLength(index);
    RangeError.checkValueInInterval(from, 0, length, 'from');
    final kept = _cache.peek(index);
    if (kept != null) {
      return indexInString(kept, table, from, length);
    }
    final start = _tree.lineStartAndLength(index);
    final at = _table.indexOfAny(table, start + from, start + length);
    return at < 0 ? -1 : at - start;
  }

  @override
  bool isAsciiLine(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
    final kept = _cache.peek(index);
    if (kept != null) {
      for (var i = 0; i < kept.length; i++) {
        if (kept.codeUnitAt(i) >= 0x80) {
          return false;
        }
      }
      return true;
    }
    final start = _tree.lineStartAndLength(index);
    var end = start + _tree.lineLengthOf;
    if (end > start && _table.codeUnitAt(end - 1) == 0x0D) {
      end--;
    }
    return _table.isAsciiRange(start, end);
  }

  /// Replaces `[start, end)` with [text] and notifies registered listeners.
  ///
  /// Replacing an empty range with empty text changes nothing and notifies
  /// nobody.
  void replaceRange(int start, int end, String text) {
    RangeError.checkValidRange(start, end, length);
    if (start == end && text.isEmpty) {
      return;
    }
    _tree.resetTouched();
    final first = _tree.lineAt(start);
    final firstStart = _tree.lineStarted;
    final head = start - firstStart;
    final last = end == start ? first : _tree.lineAt(end);
    final tail = end == start
        ? firstStart + _tree.lineLengthOf - end
        : _tree.lineStarted + _tree.lineLengthOf - end;
    final firstNl = text.indexOf('\n');
    final int breaks;
    final LeafSplice splice;
    if (firstNl < 0) {
      breaks = 0;
      final mergedLen = head + text.length + tail;
      if (first == last) {
        splice = _tree.updateLineLength(first, mergedLen);
      } else {
        _singleLen[0] = mergedLen;
        splice = _tree.replace(first, last + 1, _singleLen);
      }
    } else {
      var count = 1;
      for (var i = firstNl + 1; i < text.length; i++) {
        if (text.codeUnitAt(i) == 0x0A) {
          count++;
        }
      }
      breaks = count;
      final lengths = Int32List(breaks + 1);
      var line = 0;
      var from = 0;
      for (var i = firstNl; i < text.length; i++) {
        if (text.codeUnitAt(i) == 0x0A) {
          lengths[line++] = i - from;
          from = i + 1;
        }
      }
      lengths[line] = text.length - from;
      lengths[0] += head;
      lengths[breaks] += tail;
      splice = _tree.replace(first, last + 1, lengths);
    }
    _nodes = _tree.nodesTouched;
    _table.replace(start, end, text);
    _version++;
    _cache.invalidateEdit(first, last + 1, breaks + 1);
    final edit = LineEdit(first, last + 1, breaks + 1, leaf: splice);
    if (_listeners.length == 1) {
      _listeners[0](edit);
    } else if (_listeners.length > 1) {
      for (final listener in List.of(_listeners)) {
        // One before it may have removed it.
        if (_listeners.contains(listener)) {
          listener(edit);
        }
      }
    }
  }

  /// Inserts [text] at [offset].
  void insert(int offset, String text) => replaceRange(offset, offset, text);

  /// Removes `[start, end)`.
  void remove(int start, int end) => replaceRange(start, end, '');

  /// Registers [listener] to receive [LineEdit] notifications after each edit.
  void addEditListener(void Function(LineEdit edit) listener) =>
      _listeners.add(listener);

  /// Unregisters [listener].
  void removeEditListener(void Function(LineEdit edit) listener) =>
      _listeners.remove(listener);

  /// Opens a leaf-backed [CheckpointStore] attached to this document's tree.
  CheckpointStore openCheckpoints() {
    final slot = _freeSlots.isEmpty
        ? _tree.addSlot()
        : _tree.addSlot(_freeSlots.removeLast());
    return _LeafCheckpoints(this, slot);
  }

  /// Verifies internal tree and piece-table length invariants.
  void checkInvariants() {
    _tree.check();
    if (_tree.length != _table.length) {
      throw StateError('lines ${_tree.length} of ${_table.length}');
    }
  }
}

final class _LeafCheckpoints implements CheckpointStore {
  _LeafCheckpoints(this._doc, this._slot);

  final EditableSourceDocument _doc;
  final int _slot;
  var _released = false;

  LineTree get _tree => _doc._tree;

  @override
  int get length => _tree.leafCount;

  @override
  int lineOf(int k) => _tree.leafLine(k);

  @override
  int indexOf(int line) => _tree.leafOf(line);

  @override
  int operator [](int k) => _tree.state(k, _slot);

  @override
  void operator []=(int k, int state) => _tree.setState(k, _slot, state);

  @override
  CheckpointEdit edited(LineEdit edit) {
    final splice = edit.leaf;
    return CheckpointEdit(
      head: splice.first + 1,
      barrier: splice.first + splice.added,
      from: splice.first + splice.removed,
      moved: splice.added - splice.removed,
    );
  }

  @override
  void release() {
    if (!_released) {
      _released = true;
      _doc._freeSlots.add(_slot);
    }
  }
}
