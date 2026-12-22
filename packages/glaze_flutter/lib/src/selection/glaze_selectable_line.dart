/// Single-row selectable render wrapper with cached `RenderParagraph` lookup.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'glaze_selection_controller.dart';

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
    Color selectionColor,
  ) {
    final movedController = !identical(_controller, controller);
    if (movedController && attached) {
      _controller.detachRow(this);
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

  /// Resolves global pointer offset [global] to a clamped UTF-16 column.
  int columnAt(Offset global) {
    final paragraph = _paragraph();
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
      _selectionPaint.color = _selectionColor;
      final paragraph = _paragraph();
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
              _selectionPaint,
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
