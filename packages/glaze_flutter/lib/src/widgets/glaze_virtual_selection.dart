/// Full-document selection adapter for virtualized code lists inside
/// `SelectionArea`.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A UTF-16 position within a line-indexed document.
typedef GlazeTextPosition = ({int line, int column});

bool _isBefore(GlazeTextPosition a, GlazeTextPosition b) =>
    a.line < b.line || (a.line == b.line && a.column < b.column);

/// Zero-`RegExp` word classifier matching ASCII identifiers, digits, and
/// non-ASCII Unicode characters (excluding common whitespace/punctuation).
bool _isWordUnit(int unit) {
  if ((unit >= 0x41 && unit <= 0x5A) ||
      (unit >= 0x61 && unit <= 0x7A) ||
      (unit >= 0x30 && unit <= 0x39) ||
      unit == 0x5F) {
    return true;
  }
  if (unit >= 0xC0) {
    return true;
  }
  return false;
}

TextRange _wordAround(String text, int offset) {
  if (text.isEmpty) {
    return const TextRange.collapsed(0);
  }
  final at = offset.clamp(0, text.length - 1);
  final first = text.codeUnitAt(at);
  final isSpace = first == 0x20 || first == 0x09;
  final isWord = _isWordUnit(first);
  if (!isSpace && !isWord) {
    return TextRange(start: at, end: at + 1);
  }
  bool same(int idx) {
    final u = text.codeUnitAt(idx);
    return isWord ? _isWordUnit(u) : (u == 0x20 || u == 0x09);
  }

  var start = at;
  var end = at + 1;
  while (start > 0 && same(start - 1)) {
    start--;
  }
  while (end < text.length && same(end)) {
    end++;
  }
  return TextRange(start: start, end: end);
}

/// Manages text selection state across both mounted and unmounted rows of a
/// virtualized code view.
final class GlazeSelectionController extends ChangeNotifier {
  /// Creates a selection controller backed by `lineCount` and `lineTextOf`.
  ///
  /// Supply `lineLengthOf` to compute `contentLength` and
  /// `selectedContentRange` without allocating per-line [String] objects.
  GlazeSelectionController({
    required this._lineCount,
    required this._lineTextOf,
    this._lineLengthOf,
  });

  int _lineCount;
  String Function(int line) _lineTextOf;
  int Function(int line)? _lineLengthOf;
  int? _cachedContentLength;
  (GlazeTextPosition, GlazeTextPosition)? _cachedRangeKey;
  SelectedContentRange? _cachedSelectedRange;
  GlazeTextPosition? _start;
  GlazeTextPosition? _end;
  (GlazeTextPosition, GlazeTextPosition)? _seed;
  final _mounted = <RenderGlazeSelectableLine>{};
  var _notifyScheduled = false;
  var _disposed = false;

  /// Number of lines in the attached document.
  int get lineCount => _lineCount;

  int _lengthOfLine(int line) {
    final lenFn = _lineLengthOf;
    return lenFn != null ? lenFn(line) : _lineTextOf(line).length;
  }

  /// Total UTF-16 length of all lines plus line separators, cached per source
  /// update and zero-allocation when `lineLengthOf` is provided.
  int get contentLength {
    final cached = _cachedContentLength;
    if (cached != null) {
      return cached;
    }
    var total = 0;
    for (var i = 0; i < _lineCount; i++) {
      total += _lengthOfLine(i) + 1;
    }
    return _cachedContentLength = total;
  }

  /// Selected character range in document UTF-16 offsets, computed in a single
  /// pass without allocating line strings when `lineLengthOf` is provided.
  SelectedContentRange? get selectedContentRange {
    final ordered = selectionRange;
    if (ordered == null) {
      return null;
    }
    if (_cachedRangeKey == ordered && _cachedSelectedRange != null) {
      return _cachedSelectedRange;
    }
    final (low, high) = ordered;
    var sum = 0;
    final limitLow = math.min(low.line, _lineCount);
    for (var i = 0; i < limitLow; i++) {
      sum += _lengthOfLine(i) + 1;
    }
    final startOffset = sum + low.column;
    final limitHigh = math.min(high.line, _lineCount);
    for (var i = limitLow; i < limitHigh; i++) {
      sum += _lengthOfLine(i) + 1;
    }
    final endOffset = sum + high.column;
    _cachedRangeKey = ordered;
    return _cachedSelectedRange = SelectedContentRange(
      startOffset: startOffset,
      endOffset: endOffset,
    );
  }

  /// Updates the attached document source and clears any out-of-range edges.
  ///
  /// Notifications triggered while Flutter is in a build/layout frame are
  /// deferred until a post-frame callback.
  void updateSource({
    required int lineCount,
    required String Function(int line) lineTextOf,
    int Function(int line)? lineLengthOf,
  }) {
    _lineCount = lineCount;
    _lineTextOf = lineTextOf;
    _lineLengthOf = lineLengthOf;
    _cachedContentLength = null;
    _cachedRangeKey = null;
    _cachedSelectedRange = null;
    if (_start != null && _end != null) {
      if (lineCount == 0 ||
          _start!.line >= lineCount ||
          _end!.line >= lineCount) {
        _start = null;
        _end = null;
        _seed = null;
        _scheduleNotifySelection();
      }
    }
  }

  /// Whether a non-empty range is currently selected.
  bool get hasSelection => _start != null && _end != null && _start != _end;

  /// Ordered `(start, end)` bounds of the active selection, or `null`.
  (GlazeTextPosition, GlazeTextPosition)? get selectionRange {
    final a = _start;
    final b = _end;
    if (a == null || b == null || a == b) {
      return null;
    }
    return _isBefore(b, a) ? (b, a) : (a, b);
  }

  /// Selected text read directly from the backing document, covering off-screen
  /// unmounted lines and never including gutter digits.
  String get selectedText {
    final ordered = selectionRange;
    if (ordered == null) {
      return '';
    }
    final (low, high) = ordered;
    final out = StringBuffer();
    for (var line = low.line; line <= high.line && line < _lineCount; line++) {
      final text = _lineTextOf(line);
      final from = line == low.line ? math.min(low.column, text.length) : 0;
      final to = line == high.line
          ? math.min(high.column, text.length)
          : text.length + 1;
      if (to > from) {
        out.write(text.substring(from, math.min(to, text.length)));
      }
      if (to > text.length && line + 1 < _lineCount) {
        out.write('\n');
      }
    }
    return out.toString();
  }

  /// Returns the selected UTF-16 range on [line], or `null` if unselected.
  ///
  /// An `end` equal to `lineText.length + 1` indicates the trailing line break
  /// is selected too.
  TextRange? rangeForLine(int line, int lineLength) {
    final ordered = selectionRange;
    if (ordered == null) {
      return null;
    }
    final (low, high) = ordered;
    if (line < low.line || line > high.line) {
      return null;
    }
    final start = line == low.line ? low.column : 0;
    final end = line == high.line ? high.column : lineLength + 1;
    return start < end ? TextRange(start: start, end: end) : null;
  }

  /// Selects every character of every line in the attached document.
  void selectAll() {
    if (_lineCount == 0) {
      return;
    }
    final lastLine = _lineCount - 1;
    final lastLen = _lengthOfLine(lastLine);
    _seed = null;
    _set((line: 0, column: 0), (line: lastLine, column: lastLen));
  }

  /// Clears the active selection.
  void clear() {
    _seed = null;
    _set(null, null);
  }

  /// Sets an explicit selection between [start] and [end].
  void setSelection(GlazeTextPosition start, GlazeTextPosition end) {
    _seed = null;
    _set(start, end);
  }

  void _take(GlazeTextPosition p, TextGranularity granularity) {
    if (p.line < 0 || p.line >= _lineCount) {
      return;
    }
    final text = _lineTextOf(p.line);
    final range = granularity == TextGranularity.word
        ? _wordAround(text, p.column)
        : TextRange(start: 0, end: text.length + 1);
    final a = (line: p.line, column: range.start);
    final b = (line: p.line, column: range.end);
    _seed = (a, b);
    _set(a, b);
  }

  void _dragStart(GlazeTextPosition p) {
    _seed = null;
    _set(p, _end ?? p);
  }

  void _dragEnd(GlazeTextPosition p, TextGranularity granularity) {
    final seed = _seed;
    if (seed == null ||
        granularity == TextGranularity.character ||
        p.line < 0 ||
        p.line >= _lineCount) {
      _set(_start ?? p, p);
      return;
    }
    final text = _lineTextOf(p.line);
    final range = granularity == TextGranularity.word
        ? _wordAround(text, p.column)
        : TextRange(start: 0, end: text.length + 1);
    final lo = (line: p.line, column: range.start);
    final hi = (line: p.line, column: range.end);
    if (_isBefore(lo, seed.$1)) {
      _set(seed.$2, lo);
    } else {
      _set(seed.$1, hi);
    }
  }

  void _extend({
    required bool isEnd,
    required GlazeTextPosition Function(GlazeTextPosition) move,
  }) {
    final edge = isEnd ? _end : _start;
    if (edge == null) {
      return;
    }
    _seed = null;
    final moved = move(edge);
    _set(isEnd ? _start : moved, isEnd ? moved : _end);
  }

  GlazeTextPosition _move(
    GlazeTextPosition p, {
    required bool forward,
    required TextGranularity by,
  }) {
    if (_lineCount == 0) {
      return p;
    }
    final clampedLine = p.line.clamp(0, _lineCount - 1);
    switch (by) {
      case TextGranularity.document:
        final last = _lineCount - 1;
        return forward
            ? (line: last, column: _lengthOfLine(last))
            : (line: 0, column: 0);
      case TextGranularity.line || TextGranularity.paragraph:
        return (line: p.line, column: forward ? _lengthOfLine(clampedLine) : 0);
      case TextGranularity.word when forward:
        final text = _lineTextOf(clampedLine);
        if (p.column < text.length) {
          return (line: p.line, column: _wordAround(text, p.column).end);
        }
        final nextLine = p.line + 1;
        return nextLine >= _lineCount ? p : (line: nextLine, column: 0);
      case TextGranularity.word:
        if (p.column > 0) {
          final text = _lineTextOf(clampedLine);
          return (line: p.line, column: _wordAround(text, p.column - 1).start);
        }
        final prevLine = p.line - 1;
        return prevLine < 0
            ? p
            : (line: prevLine, column: _lengthOfLine(prevLine));
      case TextGranularity.character:
        final text = _lineTextOf(clampedLine);
        if (forward && p.column < text.length) {
          return (line: p.line, column: _stepCodePoint(text, p.column, 1));
        }
        if (!forward && p.column > 0) {
          return (line: p.line, column: _stepCodePoint(text, p.column, -1));
        }
        final nextLine = p.line + (forward ? 1 : -1);
        if (nextLine < 0 || nextLine >= _lineCount) {
          return p;
        }
        return (
          line: nextLine,
          column: forward ? 0 : _lengthOfLine(nextLine),
        );
    }
  }

  void _moveVertical({required bool down, required bool isEnd}) {
    _extend(
      isEnd: isEnd,
      move: (edge) {
        final nextLine = edge.line + (down ? 1 : -1);
        if (nextLine < 0 || nextLine >= _lineCount) {
          return edge;
        }
        final len = _lengthOfLine(nextLine);
        return (line: nextLine, column: math.min(edge.column, len));
      },
    );
  }

  static int _stepCodePoint(String text, int offset, int step) {
    final to = offset + step;
    final inPair =
        to > 0 &&
        to < text.length &&
        text.codeUnitAt(to) & 0xFC00 == 0xDC00 &&
        text.codeUnitAt(to - 1) & 0xFC00 == 0xD800;
    return inPair ? to + step : to;
  }

  void _set(GlazeTextPosition? start, GlazeTextPosition? end) {
    if (_start == start && _end == end) {
      return;
    }
    _start = start;
    _end = end;
    _cachedRangeKey = null;
    _cachedSelectedRange = null;
    _notifySelection();
  }

  void _scheduleNotifySelection() {
    if (_disposed || _notifyScheduled) {
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      _notifyScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _notifyScheduled = false;
        if (!_disposed) {
          _notifySelection();
        }
      });
    } else {
      _notifySelection();
    }
  }

  void _notifySelection() {
    if (_disposed) {
      return;
    }
    for (final row in _mounted) {
      row.markNeedsPaint();
    }
    notifyListeners();
  }

  void _notifyScroll() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _mounted.clear();
    super.dispose();
  }
}

/// Bridges a virtualized list of [GlazeSelectableLine] rows into an enclosing
/// `SelectionArea` while disabling child `RichText` selectable registration.
final class GlazeVirtualSelectable extends StatelessWidget {
  /// Creates a virtual selectable wrapper over [child].
  const GlazeVirtualSelectable({
    required this.controller,
    required this.child,
    this.verticalController,
    this.horizontalController,
    this.codeLeft = 0,
    super.key,
  });

  /// Selection controller tracking the full document range.
  final GlazeSelectionController controller;

  /// Optional vertical scroll controller for edge auto-scrolling during drag.
  final ScrollController? verticalController;

  /// Optional horizontal scroll controller for edge auto-scrolling.
  final ScrollController? horizontalController;

  /// Left inset (for example gutter width) triggering backward horizontal
  /// auto-scroll when dragging past it.
  final double codeLeft;

  /// Virtualized list subtree containing [GlazeSelectableLine] rows.
  final Widget child;

  @override
  Widget build(BuildContext context) => _GlazeVirtualSelectableBox(
    controller: controller,
    verticalController: verticalController,
    horizontalController: horizontalController,
    codeLeft: codeLeft,
    child: SelectionContainer.disabled(child: child),
  );
}

final class _GlazeVirtualSelectableBox extends SingleChildRenderObjectWidget {
  const _GlazeVirtualSelectableBox({
    required this.controller,
    required this.verticalController,
    required this.horizontalController,
    required this.codeLeft,
    required super.child,
  });

  final GlazeSelectionController controller;
  final ScrollController? verticalController;
  final ScrollController? horizontalController;
  final double codeLeft;

  @override
  RenderGlazeVirtualSelectable createRenderObject(BuildContext context) =>
      RenderGlazeVirtualSelectable(
        controller,
        verticalController,
        horizontalController,
        codeLeft,
      )..registrar = SelectionContainer.maybeOf(context);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGlazeVirtualSelectable renderObject,
  ) {
    renderObject
      ..update(controller, verticalController, horizontalController, codeLeft)
      ..registrar = SelectionContainer.maybeOf(context);
  }
}

/// Custom [Selectable] render object exposing a full virtualized code document
/// to Flutter's `SelectionArea`.
final class RenderGlazeVirtualSelectable extends RenderProxyBox
    with Selectable, SelectionRegistrant {
  /// Creates a virtual selectable render object.
  RenderGlazeVirtualSelectable(
    this._controller,
    this._vertical,
    this._horizontal,
    this._codeLeft,
  );

  GlazeSelectionController _controller;
  ScrollController? _vertical;
  ScrollController? _horizontal;
  double _codeLeft;

  static const _edgeZone = 12.0;
  static const _minStep = 4.0;
  static const _maxStep = 48.0;

  /// Updates controller and scroll dependencies.
  void update(
    GlazeSelectionController controller,
    ScrollController? vertical,
    ScrollController? horizontal,
    double codeLeft,
  ) {
    _codeLeft = codeLeft;
    if (identical(_controller, controller) &&
        identical(_vertical, vertical) &&
        identical(_horizontal, horizontal)) {
      return;
    }
    if (attached) {
      _unlisten();
    }
    _controller = controller;
    _vertical = vertical;
    _horizontal = horizontal;
    if (attached) {
      _listen();
    }
  }

  void _listen() {
    _vertical?.addListener(_onScroll);
    _horizontal?.addListener(_onScroll);
  }

  void _unlisten() {
    _vertical?.removeListener(_onScroll);
    _horizontal?.removeListener(_onScroll);
  }

  void _onScroll() {
    if (_controller.hasSelection) {
      _controller._notifyScroll();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen();
  }

  @override
  void detach() {
    _unlisten();
    super.detach();
  }

  @override
  void dispose() {
    registrar = null;
    super.dispose();
  }

  @override
  void addListener(VoidCallback listener) => _controller.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _controller.removeListener(listener);

  @override
  List<Rect> get boundingBoxes => [paintBounds];

  @override
  void pushHandleLayers(LayerLink? startHandle, LayerLink? endHandle) {}

  @override
  int get contentLength => _controller.contentLength;

  @override
  SelectedContent? getSelectedContent() => _controller.hasSelection
      ? SelectedContent(plainText: _controller.selectedText)
      : null;

  @override
  SelectedContentRange? getSelection() => _controller.selectedContentRange;

  @override
  SelectionGeometry get value {
    final ordered = _controller.selectionRange;
    if (ordered == null || !attached || !hasSize) {
      return SelectionGeometry(
        status: SelectionStatus.none,
        hasContent: _controller.lineCount > 0,
      );
    }
    final rects = <Rect>[];
    SelectionPoint? start;
    SelectionPoint? end;
    var firstMounted = _controller.lineCount;
    for (final row in _controller._mounted) {
      if (!row.hasSize) {
        continue;
      }
      firstMounted = math.min(firstMounted, row.line);
      final range = _controller.rangeForLine(row.line, row.lineLength);
      final holdsEdge =
          row.line == ordered.$1.line || row.line == ordered.$2.line;
      if (range == null && !holdsEdge) {
        continue;
      }
      final rect = MatrixUtils.transformRect(
        row.getTransformTo(this),
        Offset.zero & row.size,
      );
      if (range != null) {
        rects.add(rect);
      }
      if (row.line == ordered.$1.line) {
        start = SelectionPoint(
          localPosition: rect.bottomLeft,
          lineHeight: rect.height,
          handleType: TextSelectionHandleType.left,
        );
      }
      if (row.line == ordered.$2.line) {
        end = SelectionPoint(
          localPosition: rect.bottomRight,
          lineHeight: rect.height,
          handleType: TextSelectionHandleType.right,
        );
      }
    }
    SelectionPoint fallback(GlazeTextPosition p, {required bool left}) =>
        SelectionPoint(
          localPosition: p.line < firstMounted
              ? Offset.zero
              : size.bottomLeft(Offset.zero),
          lineHeight: 0,
          handleType: left
              ? TextSelectionHandleType.left
              : TextSelectionHandleType.right,
        );
    return SelectionGeometry(
      status: _controller.hasSelection
          ? SelectionStatus.uncollapsed
          : SelectionStatus.collapsed,
      hasContent: true,
      selectionRects: rects,
      startSelectionPoint: start ?? fallback(ordered.$1, left: true),
      endSelectionPoint: end ?? fallback(ordered.$2, left: false),
    );
  }

  GlazeTextPosition? _positionAt(Offset global) {
    final local = globalToLocal(global);
    final clamped = localToGlobal(
      Offset(
        local.dx.clamp(0, size.width),
        local.dy.clamp(0, math.max(0, size.height - 1)),
      ),
    );
    RenderGlazeSelectableLine? nearest;
    var bestGap = double.infinity;
    for (final row in _controller._mounted) {
      if (!row.hasSize) {
        continue;
      }
      final top = row.localToGlobal(Offset.zero).dy;
      final bottom = top + row.size.height;
      final gap = clamped.dy < top
          ? top - clamped.dy
          : clamped.dy >= bottom
          ? clamped.dy - bottom
          : 0.0;
      if (gap < bestGap) {
        bestGap = gap;
        nearest = row;
      }
    }
    if (nearest == null) {
      return null;
    }
    return (line: nearest.line, column: nearest.columnAt(clamped));
  }

  bool _autoScroll(Offset global) {
    final local = globalToLocal(global);
    final bottom = size.height - _edgeZone;
    final right = size.width - _edgeZone;
    final dy = local.dy < _edgeZone
        ? local.dy - _edgeZone
        : local.dy > bottom
        ? local.dy - bottom
        : 0.0;
    final dx = local.dx < _codeLeft
        ? local.dx - _codeLeft
        : local.dx > right
        ? local.dx - right
        : 0.0;
    bool step(ScrollController? controller, double past) {
      if (past == 0 || controller == null || !controller.hasClients) {
        return false;
      }
      final delta = (_minStep + past.abs() * 0.4).clamp(_minStep, _maxStep);
      final pos = controller.position;
      final to = (pos.pixels + (past.isNegative ? -delta : delta)).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if (to == pos.pixels) {
        return false;
      }
      pos.jumpTo(to);
      return true;
    }

    final movedV = step(_vertical, dy);
    return step(_horizontal, dx) || movedV;
  }

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    switch (event) {
      case SelectAllSelectionEvent():
        _controller.selectAll();
      case ClearSelectionEvent():
        _controller.clear();
      case SelectWordSelectionEvent(:final globalPosition):
        if (_positionAt(globalPosition) case final p?) {
          _controller._take(p, TextGranularity.word);
        }
      case SelectParagraphSelectionEvent(:final globalPosition):
        if (_positionAt(globalPosition) case final p?) {
          _controller._take(p, TextGranularity.paragraph);
        }
      case final SelectionEdgeUpdateEvent edge:
        final p = _positionAt(edge.globalPosition);
        if (p == null) {
          return SelectionResult.end;
        }
        if (edge.type == SelectionEventType.startEdgeUpdate) {
          _controller._dragStart(p);
          return SelectionResult.end;
        }
        _controller._dragEnd(p, edge.granularity);
        if (_controller.hasSelection && _autoScroll(edge.globalPosition)) {
          return SelectionResult.pending;
        }
      case GranularlyExtendSelectionEvent(
        :final forward,
        :final isEnd,
        :final granularity,
      ):
        _controller._extend(
          isEnd: isEnd,
          move: (edge) =>
              _controller._move(edge, forward: forward, by: granularity),
        );
      case DirectionallyExtendSelectionEvent(:final isEnd, :final direction):
        _controller._moveVertical(
          down:
              direction == SelectionExtendDirection.nextLine ||
              direction == SelectionExtendDirection.forward,
          isEnd: isEnd,
        );
      default:
        return SelectionResult.none;
    }
    return SelectionResult.end;
  }
}

/// Paints selection highlight behind one code line and maps pointer positions
/// to UTF-16 column offsets for [GlazeSelectionController].
final class GlazeSelectableLine extends SingleChildRenderObjectWidget {
  /// Creates a selectable line wrapper for [line].
  const GlazeSelectableLine({
    required this.controller,
    required this.line,
    required this.lineLength,
    required this.selectionColor,
    required super.child,
    super.key,
  });

  /// Owning virtual selection controller.
  final GlazeSelectionController controller;

  /// Zero-based line index.
  final int line;

  /// Line text length in UTF-16 code units.
  final int lineLength;

  /// Background color painted for selected ranges.
  final Color selectionColor;

  @override
  RenderGlazeSelectableLine createRenderObject(BuildContext context) =>
      RenderGlazeSelectableLine(controller, line, lineLength, selectionColor);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGlazeSelectableLine renderObject,
  ) {
    renderObject.update(controller, line, lineLength, selectionColor);
  }
}

/// Render object backing [GlazeSelectableLine].
final class RenderGlazeSelectableLine extends RenderProxyBox
    implements MouseTrackerAnnotation {
  /// Creates a render object registered with [_controller].
  RenderGlazeSelectableLine(
    this._controller,
    this._line,
    this._lineLength,
    this._selectionColor,
  );

  GlazeSelectionController _controller;
  int _line;
  int _lineLength;
  Color _selectionColor;

  static const _breakWidth = 6.0;

  /// Zero-based line index represented by this render object.
  int get line => _line;

  /// UTF-16 length of this line.
  int get lineLength => _lineLength;

  /// Updates controller binding and visual properties.
  void update(
    GlazeSelectionController controller,
    int line,
    int lineLength,
    Color selectionColor,
  ) {
    final movedController = !identical(_controller, controller);
    if (movedController && attached) {
      _controller._mounted.remove(this);
    }
    final changed =
        movedController ||
        _line != line ||
        _lineLength != lineLength ||
        _selectionColor != selectionColor;
    _controller = controller;
    _line = line;
    _lineLength = lineLength;
    _selectionColor = selectionColor;
    if (movedController && attached) {
      _controller._mounted.add(this);
    }
    if (changed) {
      markNeedsPaint();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller._mounted.add(this);
  }

  @override
  void detach() {
    _controller._mounted.remove(this);
    super.detach();
  }

  RenderParagraph? _paragraphOf(RenderObject? node) {
    if (node == null) {
      return null;
    }
    if (node is RenderParagraph) {
      return node;
    }
    RenderParagraph? found;
    node.visitChildren((child) {
      found ??= _paragraphOf(child);
    });
    return found;
  }

  /// Resolves global pointer offset [global] to a clamped UTF-16 column.
  int columnAt(Offset global) {
    final paragraph = _paragraphOf(child);
    if (paragraph == null) {
      return 0;
    }
    final local = paragraph.globalToLocal(global);
    return paragraph.getPositionForOffset(local).offset.clamp(0, _lineLength);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final range = _controller.rangeForLine(_line, _lineLength);
    if (range != null) {
      final paint = Paint()..color = _selectionColor;
      final paragraph = _paragraphOf(child);
      if (paragraph != null) {
        final textEnd = math.min(range.end, _lineLength);
        final textStart = math.min(range.start, textEnd);
        final delta =
            paragraph.localToGlobal(Offset.zero) - localToGlobal(Offset.zero);
        if (textEnd > textStart) {
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: textStart, extentOffset: textEnd),
          );
          for (final box in boxes) {
            context.canvas.drawRect(
              box.toRect().shift(offset + delta),
              paint,
            );
          }
        }
        if (range.end > _lineLength) {
          final endOffset = paragraph.getOffsetForCaret(
            TextPosition(offset: _lineLength),
            Rect.zero,
          );
          context.canvas.drawRect(
            Rect.fromLTWH(
              offset.dx + delta.dx + endOffset.dx,
              offset.dy,
              _breakWidth,
              size.height,
            ),
            paint,
          );
        }
      } else {
        context.canvas.drawRect(offset & size, paint);
      }
    }
    super.paint(context, offset);
  }

  @override
  MouseCursor get cursor => SystemMouseCursors.text;

  @override
  PointerEnterEventListener? get onEnter => null;

  @override
  PointerExitEventListener? get onExit => null;

  @override
  bool get validForMouseTracker => attached;
}
