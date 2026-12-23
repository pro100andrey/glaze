/// What a typing formatter remembers about the text of a controller.
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

/// The pairs whose closing unit the editor inserted, and what a value from the
/// undo history is known by.
///
/// A controller has one, made for its first formatter, and tells it of each
/// change.
final class TypingState {
  /// Creates the state of a controller that holds [value].
  TypingState(TextEditingValue value) {
    valueChanged(value);
  }

  // The offsets of the opening and the closing unit of each pair, side by
  // side. Each pair is inside the one before it.
  final _pairs = <int>[];

  // The history of a field gives back a value it held, with the same selection
  // object. A keyboard makes a new one.
  final _seen = List<TextSelection?>.filled(32, null);
  var _next = 0;

  // Formatters before this one, such as that of a field of one line, make a
  // new selection and keep the text. These are the texts that the latest
  // deletions of a bracket, a quote or a line break left behind. On the web
  // equal strings are identical, so they tell nothing there.
  final _removed = List<String?>.filled(4, null);
  var _nextRemoved = 0;

  String? _text;
  TextRange? _composing;
  var _hadSelection = false;
  String? _expected;
  var _open = 0;
  var _close = 0;

  /// Whether [value] is an earlier value of the controller that comes back.
  bool isRestored(TextEditingValue value) {
    final selection = value.selection;
    for (var i = 0; i < _seen.length; i++) {
      if (identical(_seen[i], selection)) {
        return true;
      }
    }
    // A string of one unit may be shared by equal texts.
    final text = value.text;
    if (!kIsWeb && text.length > 1) {
      for (var i = 0; i < _removed.length; i++) {
        if (identical(_removed[i], text)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Forgets every pair.
  void drop() {
    _pairs.clear();
    _expected = null;
  }

  /// Keeps the pair at [open] and [close] once the controller holds [text].
  void expect(String text, int open, int close) {
    _expected = text;
    _open = open;
    _close = close;
  }

  /// Whether the editor inserted the closing unit at [offset].
  bool isCloser(int offset) {
    for (var i = 1; i < _pairs.length; i += 2) {
      if (_pairs[i] == offset) {
        return true;
      }
    }
    return false;
  }

  /// Whether a pair with nothing inside starts at [offset].
  bool isEmptyPair(int offset) {
    for (var i = 0; i < _pairs.length; i += 2) {
      if (_pairs[i] == offset) {
        return _pairs[i + 1] == offset + 1;
      }
    }
    return false;
  }

  /// Moves the pairs over the change of `[start, oldEnd)` of [before] into
  /// `[start, newEnd)` of [after].
  ///
  /// Where equal units allow several such ranges, the caret of [selection]
  /// tells which one it was.
  void follow(
    String before,
    String after,
    int start,
    int oldEnd,
    int newEnd,
    TextSelection selection,
  ) {
    final length = oldEnd - start;
    if (newEnd == start &&
        (length == 1 && _isMark(before.codeUnitAt(start)) ||
            length == 2 && before.codeUnitAt(start + 1) == 0x0A)) {
      _removed[_nextRemoved] = before;
      _nextRemoved = (_nextRemoved + 1) % _removed.length;
    }
    if (_pairs.isEmpty) {
      return;
    }
    var from = start;
    final removed = oldEnd - start;
    final inserted = newEnd - start;
    if (selection.isValid && selection.isCollapsed) {
      final caret = selection.start;
      if (removed == 0) {
        final at = caret - inserted;
        if (at >= 0 && at < from && _repeats(after, at, from, inserted)) {
          from = at;
        }
      } else if (inserted == 0) {
        if (caret >= 0 &&
            caret < from &&
            _repeats(before, caret, from, removed)) {
          from = caret;
        }
      }
    }
    final to = from + removed;
    final delta = inserted - removed;
    var kept = 0;
    for (var i = 0; i < _pairs.length; i += 2) {
      final open = _pairs[i];
      final close = _pairs[i + 1];
      if (open >= from && open < to || close >= from && close < to) {
        continue;
      }
      _pairs[kept++] = open >= to ? open + delta : open;
      _pairs[kept++] = close >= to ? close + delta : close;
    }
    _pairs.length = kept;
  }

  /// Takes note of the new [value] of the controller, after [follow].
  void valueChanged(TextEditingValue value) {
    final selection = value.selection;
    if (selection.isValid &&
        (!_hadSelection ||
            !identical(value.text, _text) ||
            value.composing != _composing)) {
      _seen[_next] = selection;
      _next = (_next + 1) % _seen.length;
    }
    _hadSelection = selection.isValid;
    _text = value.text;
    _composing = value.composing;

    if (identical(value.text, _expected)) {
      _pairs
        ..add(_open)
        ..add(_close);
    }
    _expected = null;

    // A pair that the selection has left is forgotten.
    var kept = 0;
    for (var i = 0; i < _pairs.length; i += 2) {
      final open = _pairs[i];
      final close = _pairs[i + 1];
      if (selection.isValid &&
          selection.start > open &&
          selection.end <= close) {
        _pairs[kept++] = open;
        _pairs[kept++] = close;
      }
    }
    _pairs.length = kept;
  }

  /// Whether [unit] is a line break, a quote, or a bracket.
  static bool _isMark(int unit) => switch (unit) {
    0x0A || 0x22 || 0x27 || 0x60 || 0x28 || 0x29 || 0x3C || 0x3E => true,
    0x5B || 0x5D || 0x7B || 0x7D => true,
    _ => false,
  };

  /// Whether each unit of `[from, to)` equals the one [period] after it.
  static bool _repeats(String text, int from, int to, int period) {
    for (var i = from; i < to; i++) {
      if (text.codeUnitAt(i) != text.codeUnitAt(i + period)) {
        return false;
      }
    }
    return true;
  }
}
