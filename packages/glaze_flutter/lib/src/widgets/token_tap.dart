/// Finds the token under a tap. No gesture recognizer is involved, so
/// selection and outer detectors see the pointer as they would without it.
library;

import 'dart:async';
import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../span/span_builder.dart';
import 'glaze_token.dart';

/// Reports the column of the character a tap on [child] landed on.
final class GlazeTokenTapTarget extends SingleChildRenderObjectWidget {
  /// Creates a tap target over the text of line [line].
  const GlazeTokenTapTarget({
    required this.line,
    required this.onTap,
    required super.child,
    this.columnOf,
    super.key,
  });

  /// Zero-based line index.
  final int line;

  /// Called with the line and the column.
  final void Function(int line, int column) onTap;

  /// Turns a column of the drawn line into one of the source text, where they
  /// differ.
  final int Function(int line, int drawn)? columnOf;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTokenTap(
    line,
    onTap,
    columnOf,
    MediaQuery.maybeGestureSettingsOf(context),
  );

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderTokenTap).update(
      line,
      onTap,
      columnOf,
      MediaQuery.maybeGestureSettingsOf(context),
    );
  }
}

final class _RenderTokenTap extends RenderProxyBox {
  _RenderTokenTap(this._line, this.onTap, this.columnOf, this.settings);

  int _line;
  void Function(int line, int column) onTap;
  int Function(int line, int drawn)? columnOf;
  DeviceGestureSettings? settings;

  // The pointer that may still turn out to be a tap.
  int? _pointer;
  Offset _origin = Offset.zero;
  int? _pressed;
  Timer? _hold;

  void update(
    int line,
    void Function(int line, int column) tap,
    int Function(int line, int drawn)? column,
    DeviceGestureSettings? gestures,
  ) {
    // A row recycled under the pointer is not the row that was pressed.
    if (line != _line) {
      _forget();
    }
    _line = line;
    onTap = tap;
    columnOf = column;
    settings = gestures;
  }

  void _forget() {
    _pointer = null;
    _hold?.cancel();
    _hold = null;
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent) {
      if (_pointer == null &&
          event.buttons == kPrimaryButton &&
          (_pressed = _columnAt(event.position)) != null) {
        _pointer = event.pointer;
        _origin = event.position;
        // A long press is not a tap.
        _hold = Timer(kLongPressTimeout, _forget);
      }
      return;
    }
    if (event.pointer != _pointer) {
      return;
    }
    if (event is PointerCancelEvent || _strayed(event)) {
      _forget();
    } else if (event is PointerUpEvent) {
      _forget();
      final column = attached ? _columnAt(event.position) : null;
      if (column != null) {
        onTap(_line, column);
      }
    }
  }

  /// Whether the pointer went too far for the press to stay a tap.
  bool _strayed(PointerEvent event) {
    // The slop of a mouse is one pixel, less than a click may move. It may go
    // anywhere on the character it was pressed on instead.
    if (event.kind == PointerDeviceKind.mouse) {
      return _columnAt(event.position) != _pressed;
    }
    return (event.position - _origin).distance >
        computeHitSlop(event.kind, settings);
  }

  @override
  void detach() {
    _forget();
    super.detach();
  }

  /// The source column of the character drawn at [global], or null where there
  /// is none.
  int? _columnAt(Offset global) {
    final drawn = _drawnColumnAt(global);
    final source = columnOf;
    return drawn == null || source == null ? drawn : source(_line, drawn);
  }

  /// The column of the drawn line at [global].
  int? _drawnColumnAt(Offset global) {
    RenderObject? node = child;
    while (node is RenderProxyBox) {
      node = node.child;
    }
    if (node is! RenderParagraph) {
      return null;
    }
    final local = node.globalToLocal(global);
    final length = node.text.toPlainText(includeSemanticsLabels: false).length;
    // The nearest caret position: the character is on one side of it.
    final caret = node.getPositionForOffset(local).offset;
    // Widen each side until it holds a whole glyph, which may take more than
    // one code unit.
    for (var from = caret - 1; from >= 0; from--) {
      final boxes = _boxes(node, from, caret);
      if (boxes.isNotEmpty) {
        if (_contains(boxes, local)) {
          return from;
        }
        break;
      }
    }
    for (var to = caret + 1; to <= length; to++) {
      final boxes = _boxes(node, caret, to);
      if (boxes.isNotEmpty) {
        return _contains(boxes, local) ? caret : null;
      }
    }
    return null;
  }

  static List<TextBox> _boxes(RenderParagraph paragraph, int from, int to) =>
      paragraph.getBoxesForSelection(
        TextSelection(baseOffset: from, extentOffset: to),
        boxHeightStyle: BoxHeightStyle.max,
      );

  static bool _contains(List<TextBox> boxes, Offset point) {
    for (final box in boxes) {
      if (box.toRect().contains(point)) {
        return true;
      }
    }
    return false;
  }
}

/// The column of [text] whose character covers the column [drawn] of the line
/// as drawn with [tabSize].
int glazeSourceColumn(String text, int drawn, int tabSize) =>
    GlazeTabStops(tabSize).textColumn(text, drawn + 1) - 1;

/// The token at [column] of [line] in [highlighted], or in [highlighter] when
/// there is no snapshot.
///
/// Plain text is cut at white space, which by itself is not a token.
GlazeToken? glazeTokenAt(
  int line,
  int column, {
  Highlighted? highlighted,
  Highlighter? highlighter,
}) {
  if (line >= (highlighted?.lineCount ?? highlighter!.lineCount)) {
    return null;
  }
  final text = highlighted?.lineText(line) ?? highlighter!.line(line);
  var start = -1;
  var end = -1;
  var kind = TokenKind.plain;
  void visit(void _, int from, int to, TokenKind found) {
    if (from <= column && column < to) {
      start = from;
      end = to;
      kind = found;
    }
  }

  if (highlighted != null) {
    highlighted.visitLineRuns(line, null, visit, includePlain: true);
  } else {
    highlighter!.visitLineRuns(line, null, visit, includePlain: true);
  }
  if (start < 0 || end > text.length) {
    return null;
  }
  if (kind == TokenKind.plain) {
    if (_isSpace(text.codeUnitAt(column))) {
      return null;
    }
    var from = column;
    while (from > start && !_isSpace(text.codeUnitAt(from - 1))) {
      from--;
    }
    var to = column + 1;
    while (to < end && !_isSpace(text.codeUnitAt(to))) {
      to++;
    }
    start = from;
    end = to;
  }
  return GlazeToken(
    line: line,
    start: start,
    end: end,
    kind: kind,
    text: text.substring(start, end),
  );
}

bool _isSpace(int unit) => unit == 0x20 || (unit >= 0x09 && unit <= 0x0D);
