/// Pre-laid-out Canvas line-number and diff-marker gutter render primitive.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/sub_themes.dart';

/// Cached `0..9` digit and diff-mark (`+`, `−`) [TextPainter] glyphs shared
/// across every visible [GlazeGutter] row.
///
/// Pre-laying out digits once per theme/scaler avoids allocating and shaping
/// per-row `Text` widgets during high-speed virtualized scrolling.
final class GlazeGutterGlyphs {
  /// Creates pre-laid-out gutter glyphs for the provided styles and [scaler].
  GlazeGutterGlyphs({
    required this.textStyle,
    required this.activeTextStyle,
    required this.addedColor,
    required this.deletedColor,
    required this.scaler,
  }) : _digits = [
         for (var d = 0; d < 10; d++) _layout('$d', textStyle, scaler),
       ],
       _activeDigits = [
         for (var d = 0; d < 10; d++) _layout('$d', activeTextStyle, scaler),
       ],
       _addedMark = _layout(
         '+',
         textStyle.copyWith(color: addedColor),
         scaler,
       ),
       _deletedMark = _layout(
         '−',
         textStyle.copyWith(color: deletedColor),
         scaler,
       );

  /// Reuses [current] when its styles and [scaler] match [gutter]; otherwise
  /// disposes [current] and builds a new glyph atlas.
  factory GlazeGutterGlyphs.reuseOrCreate(
    GlazeGutterGlyphs? current,
    GlazeGutterTheme gutter,
    TextScaler scaler,
  ) {
    if (current != null &&
        current.matches(
          gutter.textStyle,
          gutter.activeTextStyle,
          gutter.addedColor,
          gutter.deletedColor,
          scaler,
        )) {
      return current;
    }
    current?.dispose();
    return GlazeGutterGlyphs(
      textStyle: gutter.textStyle,
      activeTextStyle: gutter.activeTextStyle,
      addedColor: gutter.addedColor,
      deletedColor: gutter.deletedColor,
      scaler: scaler,
    );
  }

  /// Normal line-number style.
  final TextStyle textStyle;

  /// Active or hovered line-number style.
  final TextStyle activeTextStyle;

  /// Color used to paint the `+` diff mark.
  final Color addedColor;

  /// Color used to paint the `−` diff mark.
  final Color deletedColor;

  /// Effective text scaler used during glyph layout.
  final TextScaler scaler;

  final List<TextPainter> _digits;
  final List<TextPainter> _activeDigits;
  final TextPainter _addedMark;
  final TextPainter _deletedMark;
  var _disposed = false;

  static TextPainter _layout(
    String text,
    TextStyle style,
    TextScaler scaler,
  ) => TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();

  /// Maximum rendered width of a single digit in [textStyle].
  double get digitWidth {
    var maxW = 0.0;
    for (var i = 0; i < _digits.length; i++) {
      final w = _digits[i].width;
      if (w > maxW) {
        maxW = w;
      }
    }
    return maxW;
  }

  /// Whether this cache matches the given styles and [scaler].
  bool matches(
    TextStyle textStyle,
    TextStyle activeTextStyle,
    Color addedColor,
    Color deletedColor,
    TextScaler scaler,
  ) =>
      this.textStyle == textStyle &&
      this.activeTextStyle == activeTextStyle &&
      this.addedColor == addedColor &&
      this.deletedColor == deletedColor &&
      this.scaler == scaler;

  /// Computes the column width required to right-align numbers up to
  /// [maxLineNumber].
  double widthForDigits(
    int maxLineNumber, {
    bool showMarks = false,
    double minWidth = 36,
    double horizontalPadding = 8,
    double markWidth = 14,
  }) {
    var digits = 1;
    var n = maxLineNumber < 1 ? 1 : maxLineNumber;
    while (n >= 10) {
      n ~/= 10;
      digits++;
    }
    final content = digits * digitWidth + horizontalPadding * 2;
    final col = content < minWidth ? minWidth : content;
    return showMarks ? col + markWidth : col;
  }

  /// Paints [number] right-aligned at [right] and vertically centered at
  /// [middle].
  void paintNumber(
    Canvas canvas,
    int number,
    double right,
    double middle, {
    bool active = false,
  }) {
    final glyphs = active ? _activeDigits : _digits;
    var x = right;
    var rest = number < 0 ? 0 : number;
    do {
      final glyph = glyphs[rest % 10];
      x -= glyph.width;
      glyph.paint(canvas, Offset(x, middle - glyph.height / 2));
      rest ~/= 10;
    } while (rest > 0);
  }

  /// Paints a `+` or `−` diff [mark] centered on [center].
  void paintMark(Canvas canvas, String? mark, Offset center) {
    final glyph = switch (mark) {
      '+' => _addedMark,
      '−' || '-' => _deletedMark,
      _ => null,
    };
    if (glyph != null) {
      glyph.paint(canvas, center - Offset(glyph.width / 2, glyph.height / 2));
    }
  }

  /// Releases all underlying [TextPainter] resources.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (var i = 0; i < _digits.length; i++) {
      _digits[i].dispose();
      _activeDigits[i].dispose();
    }
    _addedMark.dispose();
    _deletedMark.dispose();
  }
}

/// Single-row gutter displaying right-aligned line numbers and an optional
/// diff mark outside Flutter's text selection tree.
final class GlazeGutter extends LeafRenderObjectWidget {
  /// Creates a gutter row for [lineNumber].
  const GlazeGutter({
    required this.glyphs,
    required this.width,
    required this.height,
    this.lineNumber,
    this.secondaryLineNumber,
    this.lineIndex,
    this.mark,
    this.backgroundColor,
    this.dividerColor,
    this.markWidth = 0,
    this.horizontalPadding = 8,
    this.active = false,
    this.onLineTap,
    this.onLineIndexTap,
    super.key,
  });

  /// Shared pre-laid-out glyph atlas.
  final GlazeGutterGlyphs glyphs;

  /// Total gutter width in logical pixels.
  final double width;

  /// Total row height in logical pixels.
  final double height;

  /// Primary 1-based line number, or `null` to leave blank.
  final int? lineNumber;

  /// Optional secondary 1-based line number (for two-column diff gutters).
  final int? secondaryLineNumber;

  /// Optional 0-based line index passed to [onLineIndexTap] without allocating
  /// a per-row closure.
  final int? lineIndex;

  /// Optional diff marker (`'+'` or `'−'`).
  final String? mark;

  /// Optional gutter background fill.
  final Color? backgroundColor;

  /// Optional 1px right vertical divider color.
  final Color? dividerColor;

  /// Width reserved on the right edge for [mark].
  final double markWidth;

  /// Horizontal padding between numbers and gutter edges.
  final double horizontalPadding;

  /// Whether this row renders using [GlazeGutterGlyphs.activeTextStyle].
  final bool active;

  /// Invoked when the user taps the gutter row.
  final VoidCallback? onLineTap;

  /// Zero-closure alternative to [onLineTap] invoked with [lineIndex].
  final ValueChanged<int>? onLineIndexTap;

  bool get _isClickable =>
      onLineTap != null || (onLineIndexTap != null && lineIndex != null);

  void _invokeTap() {
    onLineTap?.call();
    final idx = lineIndex;
    final cb = onLineIndexTap;
    if (cb != null && idx != null) {
      cb(idx);
    }
  }

  @override
  RenderGlazeGutter createRenderObject(BuildContext context) =>
      RenderGlazeGutter()..update(this);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGlazeGutter renderObject,
  ) {
    renderObject.update(this);
  }
}

/// Render object backing [GlazeGutter].
final class RenderGlazeGutter extends RenderBox
    implements MouseTrackerAnnotation {
  GlazeGutter? _widget;
  var _hovered = false;
  final _fillPaint = Paint();
  final _dividerPaint = Paint()..strokeWidth = 1;
  late final _tap = TapGestureRecognizer(debugOwner: this)..onTap = _handleTap;

  void _handleEnter(PointerEnterEvent _) {
    if (_of._isClickable && !_hovered) {
      _hovered = true;
      markNeedsPaint();
    }
  }

  void _handleExit(PointerExitEvent _) {
    if (_hovered) {
      _hovered = false;
      markNeedsPaint();
    }
  }

  void _handleTap() => _widget?._invokeTap();

  /// Applies updated widget properties with minimal layout/paint invalidation.
  void update(GlazeGutter widget) {
    final prev = _widget;
    _widget = widget;
    if (prev == null ||
        prev.width != widget.width ||
        prev.height != widget.height) {
      markNeedsLayout();
    } else if (!identical(prev.glyphs, widget.glyphs) ||
        prev.lineNumber != widget.lineNumber ||
        prev.secondaryLineNumber != widget.secondaryLineNumber ||
        prev.mark != widget.mark ||
        prev.backgroundColor != widget.backgroundColor ||
        prev.dividerColor != widget.dividerColor ||
        prev.markWidth != widget.markWidth ||
        prev.horizontalPadding != widget.horizontalPadding ||
        prev.active != widget.active) {
      markNeedsPaint();
    }
    final clickable = widget._isClickable;
    if (!clickable && _hovered) {
      _hovered = false;
      markNeedsPaint();
    }
    if (prev == null ||
        prev._isClickable != clickable ||
        (clickable &&
            (prev.lineNumber != widget.lineNumber ||
                prev.secondaryLineNumber != widget.secondaryLineNumber ||
                prev.lineIndex != widget.lineIndex))) {
      markNeedsSemanticsUpdate();
    }
  }

  GlazeGutter get _of => _widget!;

  @override
  void performLayout() {
    size = constraints.constrain(Size(_of.width, _of.height));
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      constraints.constrain(Size(_of.width, _of.height));

  @override
  double computeMinIntrinsicWidth(double height) => _of.width;

  @override
  double computeMaxIntrinsicWidth(double height) => _of.width;

  @override
  double computeMinIntrinsicHeight(double width) => _of.height;

  @override
  double computeMaxIntrinsicHeight(double width) => _of.height;

  @override
  bool hitTestSelf(Offset position) => _of._isClickable;

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent && _of._isClickable) {
      _tap.addPointer(event);
    }
  }

  @override
  MouseCursor get cursor =>
      _of._isClickable ? SystemMouseCursors.click : MouseCursor.defer;

  @override
  PointerEnterEventListener? get onEnter => _handleEnter;

  @override
  PointerExitEventListener? get onExit => _handleExit;

  @override
  bool get validForMouseTracker => attached;

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    final w = _widget;
    if (w == null || !w._isClickable) {
      return;
    }
    config
      ..isSemanticBoundary = true
      ..isButton = true
      ..textDirection = TextDirection.ltr
      ..onTap = _handleTap;
    // A row that shows no number, such as a header of a diff, is not a line.
    if (w.lineNumber ?? w.secondaryLineNumber case final number?) {
      config.label = 'Line $number';
    } else if (w.lineIndex case final index?) {
      config.label = 'Row ${index + 1}';
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final w = _of;
    final canvas = context.canvas;
    if (w.backgroundColor case final fill?) {
      _fillPaint.color = fill;
      canvas.drawRect(offset & size, _fillPaint);
    }
    final middle = offset.dy + size.height / 2;
    final numAreaWidth = size.width - w.markWidth;
    final isActive = w.active || _hovered;
    final primary = w.lineNumber;
    final secondary = w.secondaryLineNumber;

    if (secondary != null) {
      final colWidth = numAreaWidth / 2;
      w.glyphs.paintNumber(
        canvas,
        secondary,
        offset.dx + colWidth - w.horizontalPadding,
        middle,
        active: isActive,
      );
      if (primary != null) {
        w.glyphs.paintNumber(
          canvas,
          primary,
          offset.dx + numAreaWidth - w.horizontalPadding,
          middle,
          active: isActive,
        );
      }
    } else if (primary != null) {
      w.glyphs.paintNumber(
        canvas,
        primary,
        offset.dx + numAreaWidth - w.horizontalPadding,
        middle,
        active: isActive,
      );
    }

    if (w.markWidth > 0 && w.mark != null) {
      w.glyphs.paintMark(
        canvas,
        w.mark,
        Offset(offset.dx + numAreaWidth + w.markWidth / 2, middle),
      );
    }

    if (w.dividerColor case final divider?) {
      _dividerPaint.color = divider;
      canvas.drawLine(
        Offset(offset.dx + size.width - 0.5, offset.dy),
        Offset(offset.dx + size.width - 0.5, offset.dy + size.height),
        _dividerPaint,
      );
    }
  }

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }
}
