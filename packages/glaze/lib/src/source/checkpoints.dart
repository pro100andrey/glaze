/// Checkpoint storage for incremental lexing: [CheckpointStore] and
/// [FlatCheckpoints].
library;

import 'dart:typed_data';

/// A line edit replacing `[start, end)` with [inserted] lines.
final class LineEdit {
  /// Describes replacing `[start, end)` with [inserted] lines and optional
  /// B-tree [leaf] splice metadata.
  const LineEdit(
    this.start,
    this.end,
    this.inserted, {
    this.leaf = const LeafSplice.none(),
  });

  /// First replaced line index.
  final int start;

  /// Exclusive end line index in the pre-edit text.
  final int end;

  /// Number of replacement lines.
  final int inserted;

  /// Leaf-level splice metadata for tree-backed documents.
  final LeafSplice leaf;

  @override
  String toString() => 'LineEdit($start, $end, $inserted)';
}

/// Leaf replacement summary for a B-tree checkpoint store.
final class LeafSplice {
  /// Replaces [removed] leaves starting at [first] with [added] leaves.
  const LeafSplice(this.first, this.removed, this.added);

  /// Empty splice used when no leaves exist.
  const LeafSplice.none() : first = 0, removed = 0, added = 0;

  /// Index of the first replaced leaf.
  final int first;

  /// Count of leaves removed.
  final int removed;

  /// Count of leaves inserted.
  final int added;
}

/// Summary of how a [LineEdit] shifted checkpoints.
final class CheckpointEdit {
  /// Creates a checkpoint update summary.
  const CheckpointEdit({
    required this.head,
    required this.barrier,
    required this.from,
    required this.moved,
  });

  /// Number of leading checkpoints unaffected by the edit.
  final int head;

  /// First checkpoint after the edit whose prior state remains valid for
  /// early-exit convergence.
  final int barrier;

  /// First checkpoint index shifted by [moved].
  final int from;

  /// Index delta applied to checkpoints at or after [from].
  final int moved;
}

/// Stores lexer state ids at checkpoint lines (`-1` means unknown).
abstract interface class CheckpointStore {
  /// Total number of checkpoints (at least `1`, with checkpoint `0` at line
  /// `0` in root state).
  int get length;

  /// Line index where checkpoint [k] begins.
  int lineOf(int k);

  /// Last checkpoint index starting at or before [line].
  int indexOf(int line);

  /// State id stored at checkpoint [k], or negative when unknown.
  int operator [](int k);

  /// Sets the state id stored at checkpoint [k].
  void operator []=(int k, int state);

  /// Applies [edit] to the store and returns affected checkpoint bounds.
  CheckpointEdit edited(LineEdit edit);

  /// Releases any resources held by this store on its backing document.
  void release();
}

/// Fixed-interval checkpoints stored in an unboxed [Int32List].
final class FlatCheckpoints implements CheckpointStore {
  /// Creates checkpoints every [interval] lines for a source whose current line
  /// count is read from [lineCount].
  FlatCheckpoints(this.interval, this.lineCount) {
    final total = (lineCount() - 1) ~/ interval + 1;
    _states = Int32List(total)..fillRange(0, total, -1);
    _states[0] = 0;
  }

  /// Number of lines between consecutive checkpoints.
  final int interval;

  /// Callback returning the current line count of the source.
  final int Function() lineCount;

  late Int32List _states;

  @override
  int get length => _states.length;

  @override
  int lineOf(int k) => k * interval;

  @override
  int indexOf(int line) => line ~/ interval;

  @override
  int operator [](int k) => _states[k];

  @override
  void operator []=(int k, int state) => _states[k] = state;

  @override
  CheckpointEdit edited(LineEdit edit) {
    final start = edit.start;
    final end = edit.end;
    final inserted = edit.inserted;
    final total = (lineCount() - 1) ~/ interval + 1;
    final before = _states.length;
    final head = _least(_least(before, total), start ~/ interval + 1);
    final delta = inserted - (end - start);
    final shift = delta % interval == 0 ? delta ~/ interval : null;
    final old = _states;
    final sameSize = total == before;
    final states = sameSize ? old : Int32List(total);
    if (!sameSize) {
      for (var k = 0; k < head; k++) {
        states[k] = old[k];
      }
    }
    var barrier = total;
    if (shift != null) {
      if (shift > 0) {
        // Iterate backwards when shifting right in place to avoid clobbering.
        for (var k = total - 1; k >= head; k--) {
          final was = k - shift;
          if (was >= 0 &&
              was < before &&
              k * interval >= start + inserted &&
              was * interval >= end) {
            states[k] = old[was];
          } else {
            states[k] = -1;
          }
        }
      } else {
        for (var k = head; k < total; k++) {
          final was = k - shift;
          if (was >= 0 &&
              was < before &&
              k * interval >= start + inserted &&
              was * interval >= end) {
            states[k] = old[was];
          } else {
            states[k] = -1;
          }
        }
      }
      barrier = _least(
        total,
        _most(head, (start + inserted + interval - 1) ~/ interval),
      );
    } else {
      states.fillRange(head, total, -1);
    }
    _states = states;
    return CheckpointEdit(
      head: head,
      barrier: barrier,
      from: (end + interval - 1) ~/ interval,
      moved: shift ?? 0,
    );
  }

  @override
  void release() {}

  static int _least(int a, int b) => a < b ? a : b;
  static int _most(int a, int b) => a > b ? a : b;
}
