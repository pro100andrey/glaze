/// Single-row selectable render wrapper with cached `RenderParagraph` lookup.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../span/span_builder.dart';
import 'glaze_selection_controller.dart';

/// Paints selection highlight behind one code line and maps pointer positions
/// to UTF-16 column offsets for [GlazeSelectionController].
///
/// Columns are those of the source text. Where [child] shows the tabs of the
/// line as spaces, [text] and [tabSize] say how to get from one to the other.
final class GlazeSelectableLine extends SingleChildRenderObjectWidget {
  /// Creates a selectable line wrapper for [line].
  const GlazeSelectableLine({
    required this.controller,
    required this.line,
    required this.lineLength,
    required this.selectionColor,
    required super.child,
    this.text,
    this.tabSize = 0,
    super.key,
  });

  /// Owning virtual selection controller.
  final GlazeSelectionController controller;

  /// Zero-based line index.
  final int line;

  /// Line text length in UTF-16 code units, of the source text.
  final int lineLength;

  /// Source text of the line. It is read only with a [tabSize] above 0.
  final String? text;

  /// Tab size [child] is drawn with, that of its [GlazeSpanBuilder]; 0 or less
  /// where it shows tabs as they are.
  final int tabSize;

  /// Background color painted for selected ranges.
  final Color selectionColor;

  @override
  RenderGlazeSelectableLine createRenderObject(BuildContext context) =>
      RenderGlazeSelectableLine(
        controller,
        line,
        lineLength,
        selectionColor,
        text: text,
        tabSize: tabSize,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGlazeSelectableLine renderObject,
  ) {
    renderObject.update(
      controller,
      line,
      lineLength,
      selectionColor,
      text: text,
      tabSize: tabSize,
    );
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
    this._selectionColor, {
    String? text,
    int tabSize = 0,
  }) : _tabbedText = tabSize > 0 ? text : null,
       _tabSize = tabSize;

  GlazeSelectionController _controller;
  int _line;
  int _lineLength;
  Color _selectionColor;
  // Null unless the columns of the paragraph may differ from the source.
  String? _tabbedText;
  int _tabSize;
  RenderParagraph? _cachedParagraph;
  var _paragraphSearched = false;
  final _selectionPaint = Paint();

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
    Color selectionColor, {
    String? text,
    int tabSize = 0,
  }) {
    final tabbedText = tabSize > 0 ? text : null;
    final movedController = !identical(_controller, controller);
    if (movedController && attached) {
      _controller.detachRow(this);
    }
    final changed =
        movedController ||
        _line != line ||
        _lineLength != lineLength ||
        _selectionColor != selectionColor ||
        _tabbedText != tabbedText ||
        _tabSize != tabSize;
    _tabbedText = tabbedText;
    _tabSize = tabSize;
    _controller = controller;
    _line = line;
    _lineLength = lineLength;
    _selectionColor = selectionColor;
    if (movedController && attached) {
      _controller.attachRow(this);
    }
    if (changed) {
      markNeedsPaint();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.attachRow(this);
  }

  @override
  void detach() {
    _controller.detachRow(this);
    _cachedParagraph = null;
    _paragraphSearched = false;
    super.detach();
  }

  @override
  void adoptChild(RenderObject child) {
    _cachedParagraph = null;
    _paragraphSearched = false;
    super.adoptChild(child);
  }

  @override
  void dropChild(RenderObject child) {
    _cachedParagraph = null;
    _paragraphSearched = false;
    super.dropChild(child);
  }

  RenderParagraph? _findParagraph(RenderObject? node) {
    if (node == null) {
      return null;
    }
    if (node is RenderParagraph) {
      return node;
    }
    RenderParagraph? found;
    node.visitChildren((child) {
      found ??= _findParagraph(child);
    });
    return found;
  }

  RenderParagraph? _paragraph() {
    final cached = _cachedParagraph;
    if (cached != null && cached.attached) {
      return cached;
    }
    if (_paragraphSearched && cached == null) {
      return null;
    }
    final found = _findParagraph(child);
    _cachedParagraph = found;
    _paragraphSearched = true;
    return found;
  }

  /// Resolves global pointer offset [global] to a clamped UTF-16 column of the
  /// source text.
  ///
  /// A point inside the spaces of a tab goes to the nearer side of the tab, or,
  /// with [word], to the column of the tab, where its word begins.
  int columnAt(Offset global, {bool word = false}) {
    final paragraph = _paragraph();
    if (paragraph == null) {
      return 0;
    }
    final local = paragraph.globalToLocal(global);
    var column = paragraph.getPositionForOffset(local).offset;
    if (_tabbedText case final text?) {
      column = _sourceColumn(paragraph, text, column, local, word: word);
    }
    return column.clamp(0, _lineLength);
  }

  int _sourceColumn(
    RenderParagraph paragraph,
    String text,
    int drawn,
    Offset local, {
    required bool word,
  }) {
    final stops = GlazeTabStops(_tabSize);
    // Inside a tab this is the column after it.
    final after = stops.textColumn(text, drawn);
    if (after == 0 ||
        text.codeUnitAt(after - 1) != 0x09 ||
        stops.drawnColumn(text, after) <= drawn) {
      return after;
    }
    if (word) {
      return after - 1;
    }
    Offset caret(int column) => paragraph.getOffsetForCaret(
      TextPosition(offset: stops.drawnColumn(text, column)),
      Rect.zero,
    );
    // Carets on one line differ in dx only; a wrap may part them.
    final toLeft = (local - caret(after - 1)).distanceSquared;
    return toLeft < (local - caret(after)).distanceSquared ? after - 1 : after;
  }

  int _drawnColumn(int column) {
    final text = _tabbedText;
    return text == null
        ? column
        : GlazeTabStops(_tabSize).drawnColumn(text, column);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final range = _controller.rangeForLine(_line, _lineLength);
    if (range != null) {
      _selectionPaint.color = _selectionColor;
      final paragraph = _paragraph();
      if (paragraph != null) {
        final textEnd = math.min(range.end, _lineLength);
        final textStart = math.min(range.start, textEnd);
        final delta =
            paragraph.localToGlobal(Offset.zero) - localToGlobal(Offset.zero);
        if (textEnd > textStart) {
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(
              baseOffset: _drawnColumn(textStart),
              extentOffset: _drawnColumn(textEnd),
            ),
          );
          for (final box in boxes) {
            context.canvas.drawRect(
              box.toRect().shift(offset + delta),
              _selectionPaint,
            );
          }
        }
        if (range.end > _lineLength) {
          final endOffset = paragraph.getOffsetForCaret(
            TextPosition(offset: _drawnColumn(_lineLength)),
            Rect.zero,
          );
          context.canvas.drawRect(
            Rect.fromLTWH(
              offset.dx + delta.dx + endOffset.dx,
              offset.dy,
              _breakWidth,
              size.height,
            ),
            _selectionPaint,
          );
        }
      } else {
        context.canvas.drawRect(offset & size, _selectionPaint);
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
