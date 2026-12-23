/// What surrounds the text of a code field: [GlazeCodeFieldFrame].
library;

import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../controller/glaze_editing_controller.dart';
import '../theme/glaze_theme_data.dart';
import 'glaze_gutter.dart';

/// Paints the background, the line numbers, and the current line of a code
/// field around [child], which holds its [EditableText].
///
/// All of it is painted from the positions of the text after layout, so that a
/// wrapped line, and a line of any height, has its number beside its first row.
/// Numbers are not part of semantics.
final class GlazeCodeFieldFrame extends SingleChildRenderObjectWidget {
  /// Creates the frame of a field of [controller].
  const GlazeCodeFieldFrame({
    required this.controller,
    required this.theme,
    required this.textScaler,
    required this.showLineNumbers,
    required this.showActiveLine,
    required this.watchWraps,
    required this.scrolls,
    required this.onVisibleLines,
    required this.onWrappedLine,
    super.child,
    super.key,
  });

  /// The controller of the field.
  final GlazeEditingController controller;

  /// The colors, and the style of the numbers.
  final GlazeThemeData theme;

  /// Scales the numbers.
  final TextScaler textScaler;

  /// Whether there is a gutter with line numbers.
  final bool showLineNumbers;

  /// Whether the line of the caret is filled.
  final bool showActiveLine;

  /// Whether [onWrappedLine] is called.
  final bool watchWraps;

  /// What moves the text: the scroll controllers and positions around it.
  final List<Listenable> scrolls;

  /// Told the first and the last line that can be seen, while painting.
  final void Function(int first, int last) onVisibleLines;

  /// Told a visible line that takes more than one row, while painting.
  final void Function(int line) onWrappedLine;

  @override
  RenderGlazeCodeFieldFrame createRenderObject(BuildContext context) =>
      RenderGlazeCodeFieldFrame(this);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGlazeCodeFieldFrame renderObject,
  ) {
    renderObject.frame = this;
  }
}

/// Render object backing [GlazeCodeFieldFrame].
final class RenderGlazeCodeFieldFrame extends RenderShiftedBox
    with RelayoutWhenSystemFontsChangeMixin {
  /// Creates the render object for [frame].
  RenderGlazeCodeFieldFrame(GlazeCodeFieldFrame frame)
    : _frame = frame,
      super(null);

  GlazeCodeFieldFrame _frame;
  GlazeGutterGlyphs? _glyphs;
  Listenable? _scrolls;
  RenderEditable? _editable;
  var _gutterWidth = 0.0;
  final _paint = Paint();

  /// Width of the gutter, `0` without line numbers.
  double get gutterWidth => _gutterWidth;

  /// Line numbers that the last paint drew, where asserts run.
  @visibleForTesting
  final List<({int number, double middle})> paintedNumbers = [];

  /// The fill of the current line in the last paint, where asserts run.
  @visibleForTesting
  Rect? paintedActiveLine;

  /// What to paint.
  GlazeCodeFieldFrame get frame => _frame;

  set frame(GlazeCodeFieldFrame next) {
    final old = _frame;
    _frame = next;
    if (attached &&
        (!identical(old.controller, next.controller) ||
            !_sameScrolls(old.scrolls, next.scrolls))) {
      _unlisten(old);
      _listen();
    }
    if (old.showLineNumbers != next.showLineNumbers ||
        old.textScaler != next.textScaler ||
        old.theme.gutter != next.theme.gutter ||
        !identical(old.controller, next.controller)) {
      markNeedsLayout();
    }
    markNeedsPaint();
  }

  static bool _sameScrolls(List<Listenable> a, List<Listenable> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }

  void _listen() {
    _scrolls = Listenable.merge(_frame.scrolls)..addListener(markNeedsPaint);
    _frame.controller.addListener(_handleValue);
  }

  void _unlisten(GlazeCodeFieldFrame frame) {
    _scrolls?.removeListener(markNeedsPaint);
    frame.controller.removeListener(_handleValue);
  }

  void _handleValue() {
    if (_frame.showLineNumbers && _gutterWidth != _measureGutter()) {
      markNeedsLayout();
    }
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen();
    markNeedsPaint();
  }

  @override
  void detach() {
    _unlisten(_frame);
    super.detach();
  }

  @override
  void dispose() {
    _glyphs?.dispose();
    _glyphs = null;
    super.dispose();
  }

  double _measureGutter() {
    if (!_frame.showLineNumbers) {
      return 0;
    }
    final gutter = _frame.theme.gutter;
    final glyphs = _glyphs = GlazeGutterGlyphs.reuseOrCreate(
      _glyphs,
      gutter,
      _frame.textScaler,
    );
    return glyphs.widthForDigits(
      _frame.controller.document.lineCount,
      minWidth: gutter.minWidth,
      horizontalPadding: gutter.horizontalPadding,
    );
  }

  /// What [constraints] leave to the child beside a gutter of [gutter].
  static BoxConstraints _beside(BoxConstraints constraints, double gutter) {
    final width = constraints.maxWidth - gutter;
    final inner = width < 0 ? 0.0 : width;
    return BoxConstraints(
      minWidth: inner,
      maxWidth: inner,
      minHeight: constraints.minHeight,
      maxHeight: constraints.maxHeight,
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _measureGutter() + child!.getMinIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _measureGutter() + child!.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      child!.getMinIntrinsicHeight(_inside(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      child!.getMaxIntrinsicHeight(_inside(width));

  double _inside(double width) {
    final inner = width - _measureGutter();
    return inner < 0 ? 0 : inner;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final inner = child!.getDryLayout(_beside(constraints, _measureGutter()));
    return constraints.constrain(Size(constraints.maxWidth, inner.height));
  }

  @override
  void performLayout() {
    final constraints = this.constraints;
    if (!constraints.hasBoundedWidth) {
      throw FlutterError.fromParts([
        ErrorSummary('GlazeCodeField was given an unbounded width.'),
        ErrorHint(
          'A text field cannot choose its own width. In a Row or in a '
          'horizontal scroll view, give it one with Expanded or SizedBox.',
        ),
      ]);
    }
    _gutterWidth = _measureGutter();
    final child = this.child!
      ..layout(_beside(constraints, _gutterWidth), parentUsesSize: true);
    (child.parentData! as BoxParentData).offset = Offset(_gutterWidth, 0);
    size = constraints.constrain(
      Size(constraints.maxWidth, child.size.height),
    );
  }

  static RenderEditable? _findEditable(RenderObject? node) {
    if (node == null || node is RenderEditable) {
      return node as RenderEditable?;
    }
    RenderEditable? found;
    node.visitChildren((child) => found ??= _findEditable(child));
    return found;
  }

  /// The part of [editable] that no ancestor clips away, in its coordinates.
  static Rect _visibleRect(RenderEditable editable) {
    var rect = Offset.zero & editable.size;
    RenderObject child = editable;
    for (var parent = child.parent; parent != null; parent = parent.parent) {
      final clip = parent.describeApproximatePaintClip(child);
      if (clip != null) {
        final back = Matrix4.tryInvert(editable.getTransformTo(parent));
        if (back != null) {
          rect = rect.intersect(MatrixUtils.transformRect(back, clip));
        }
      }
      child = parent;
    }
    return rect;
  }

  /// Fills [middles] between [from] and [to], which are known.
  ///
  /// A line takes one row at least, so where two lines are as many rows apart
  /// as lines, each between them takes one, and need not be asked about.
  static void _between(
    Float64List middles,
    int from,
    int to,
    double row,
    double Function(int at) middleOf,
  ) {
    if (to - from < 2) {
      return;
    }
    if (middles[to] - middles[from] < (to - from + 0.5) * row) {
      for (var i = from + 1; i < to; i++) {
        middles[i] = middles[from] + (i - from) * row;
      }
      return;
    }
    final half = (from + to) >> 1;
    middles[half] = middleOf(half);
    _between(middles, from, half, row, middleOf);
    _between(middles, half, to, row, middleOf);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final frame = _frame;
    final canvas = context.canvas;
    _paint.color = frame.theme.backgroundColor;
    canvas.drawRect(offset & size, _paint);
    if (frame.showLineNumbers) {
      _paint.color = frame.theme.gutter.backgroundColor;
      canvas.drawRect(offset & Size(_gutterWidth, size.height), _paint);
    }
    paintedNumbers.clear();
    paintedActiveLine = null;
    var editable = _editable;
    if (editable == null || !editable.attached) {
      editable = _editable = _findEditable(child);
    }
    if (editable != null && editable.hasSize) {
      _paintLines(canvas, offset, editable);
    }
    if (frame.showLineNumbers) {
      _paint.color = frame.theme.gutter.dividerColor;
      canvas.drawRect(
        offset + Offset(_gutterWidth - 1, 0) & Size(1, size.height),
        _paint,
      );
    }
    super.paint(context, offset);
  }

  void _paintLines(Canvas canvas, Offset offset, RenderEditable editable) {
    final visible = _visibleRect(editable);
    if (visible.width <= 0 || visible.height <= 0) {
      return;
    }
    final frame = _frame;
    final document = frame.controller.document;
    int lineAtY(double y) {
      final at = editable.getPositionForPoint(
        editable.localToGlobal(Offset(visible.left + 1, y)),
      );
      return document.lineAt(at.offset.clamp(0, document.length));
    }

    final first = lineAtY(visible.top + 0.5);
    final last = lineAtY(visible.bottom - 0.5);
    frame.onVisibleLines(first, last);

    final selection = frame.controller.selection;
    final caretLine =
        frame.showActiveLine &&
            selection.isValid &&
            selection.extentOffset <= document.length
        ? document.lineAt(selection.extentOffset)
        : -1;
    if (!frame.showLineNumbers && caretLine < 0 && !frame.watchWraps) {
      return;
    }

    final transform = editable.getTransformTo(this);
    final area = MatrixUtils.transformRect(transform, visible);
    final shift = area.top - visible.top;
    final row = editable.preferredLineHeight;
    // The caret is in the middle of its row.
    double middleAt(int textOffset) =>
        editable
            .getLocalRectForCaret(TextPosition(offset: textOffset))
            .center
            .dy +
        shift;

    canvas
      ..save()
      ..clipRect(
        Rect.fromLTRB(
          offset.dx,
          offset.dy + area.top,
          offset.dx + size.width,
          offset.dy + area.bottom,
        ),
      );
    if (caretLine >= first && caretLine <= last) {
      final start = document.lineStart(caretLine);
      final fill = Rect.fromLTRB(
        0,
        middleAt(start) - row / 2,
        size.width,
        middleAt(start + document.lineLength(caretLine)) + row / 2,
      );
      assert(() {
        paintedActiveLine = fill;
        return true;
      }(), 'Kept for tests.');
      _paint.color = frame.theme.overlays.activeLineColor;
      canvas.drawRect(fill.shift(offset), _paint);
    }
    if (frame.showLineNumbers || frame.watchWraps) {
      final right =
          offset.dx + _gutterWidth - frame.theme.gutter.horizontalPadding;
      // One line past the last, to tell how many rows that one takes.
      final end = last + 1 < document.lineCount ? last + 1 : last;
      final middles = Float64List(end - first + 1);
      middles[0] = middleAt(document.lineStart(first));
      if (end > first) {
        middles[end - first] = middleAt(document.lineStart(end));
        _between(
          middles,
          0,
          end - first,
          row,
          (at) => middleAt(document.lineStart(first + at)),
        );
      }
      for (var line = first; line <= last; line++) {
        final middle = middles[line - first];
        if (frame.showLineNumbers) {
          assert(() {
            paintedNumbers.add((number: line + 1, middle: middle));
            return true;
          }(), 'Kept for tests.');
          _glyphs!.paintNumber(
            canvas,
            line + 1,
            right,
            offset.dy + middle,
            active: line == caretLine,
          );
        }
        if (frame.watchWraps) {
          final next = line < end
              ? middles[line - first + 1] - row
              : middleAt(document.lineStart(line) + document.lineLength(line));
          if (next - middle > row / 2) {
            frame.onWrappedLine(line);
          }
        }
      }
    }
    canvas.restore();
  }
}
