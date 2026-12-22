/// Virtualized code viewport (`GlazeCodeView` and `SliverGlazeCode`) built
/// for 100,000+ line files with pinned gutters, paint-only horizontal panning,
/// search reveal, and full-document virtual selection.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:glaze/glaze.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/glaze_search_controller.dart';
import '../controller/glaze_stream_controller.dart';
import '../span/language_spec.dart';
import '../span/line_overlay.dart';
import '../span/span_builder.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';
import 'glaze_gutter.dart';
import 'glaze_horizontal_shift.dart';
import 'glaze_line.dart';
import 'glaze_virtual_selection.dart';

/// Imperative controller coordinating scrolling and horizontal panning for a
/// [GlazeCodeView].
final class GlazeCodeViewController {
  /// Creates a controller with optional caller-owned scroll controllers.
  GlazeCodeViewController({
    ScrollController? verticalController,
    ScrollController? horizontalController,
  }) : verticalController = verticalController ?? ScrollController(),
       horizontalController = horizontalController ?? ScrollController(),
       _ownsVertical = verticalController == null,
       _ownsHorizontal = horizontalController == null {
    this.horizontalController.addListener(_syncHorizontal);
  }

  /// Vertical scroll controller bound to the code viewport.
  final ScrollController verticalController;

  /// Horizontal scroll controller driving paint-only panning.
  final ScrollController horizontalController;

  final bool _ownsVertical;
  final bool _ownsHorizontal;
  final _horizontalOffset = ValueNotifier<double>(0);
  var _lineExtent = 18.85;
  var _lineCount = 0;

  /// Paint-only horizontal shift offset listenable.
  ValueListenable<double> get horizontalOffset => _horizontalOffset;

  void _syncHorizontal() {
    if (horizontalController.hasClients) {
      _horizontalOffset.value = horizontalController.offset;
    }
  }

  void _attachMetrics(double lineExtent, int lineCount) {
    _lineExtent = lineExtent;
    _lineCount = lineCount;
  }

  /// Scrolls the viewport vertically so 0-based [line] sits at [alignment]
  /// (`0.0` top, `0.5` center).
  void scrollToLine(int line, {double alignment = 0.2}) {
    if (!verticalController.hasClients || _lineCount == 0) {
      return;
    }
    final clampedLine = line.clamp(0, _lineCount - 1);
    final pos = verticalController.position;
    final target =
        clampedLine * _lineExtent - pos.viewportDimension * alignment;
    verticalController.jumpTo(
      target.clamp(pos.minScrollExtent, pos.maxScrollExtent),
    );
  }

  /// Ensures UTF-16 [column] is visible horizontally when panning is active.
  void revealColumn(int column, double charAdvance) {
    if (!horizontalController.hasClients) {
      return;
    }
    final pos = horizontalController.position;
    final x = column * charAdvance;
    const margin = 24.0;
    if (x >= pos.pixels && x <= pos.pixels + pos.viewportDimension - margin) {
      return;
    }
    final target = x - pos.viewportDimension * 0.3;
    horizontalController.jumpTo(
      target.clamp(pos.minScrollExtent, pos.maxScrollExtent),
    );
  }

  /// Releases internally owned scroll controllers and offset notifier.
  void dispose() {
    horizontalController.removeListener(_syncHorizontal);
    _horizontalOffset.dispose();
    if (_ownsVertical) {
      verticalController.dispose();
    }
    if (_ownsHorizontal) {
      horizontalController.dispose();
    }
  }
}

/// Reusable virtualized sliver rendering lines from `code`, `utf8Bytes`,
/// `highlighted`, `highlighter`, or `streamController`.
final class SliverGlazeCode extends StatefulWidget {
  /// Creates a virtualized code sliver.
  const SliverGlazeCode({
    this.code,
    this.utf8Bytes,
    this.highlighted,
    this.highlighter,
    this.streamController,
    this.language,
    this.path,
    this.fence,
    this.registry,
    this.theme,
    this.showLineNumbers = true,
    this.softWrap = false,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.searchController,
    this.selectionController,
    this.horizontalOffset,
    this.overlaysForLine,
    this.onLineTap,
    this.checkpointsPerFrame = 8,
    this.metricsController,
    super.key,
  });

  /// Plain string source (ignored when a higher-priority source is provided).
  final String? code;

  /// Pure UTF-8 bytes source indexed without copying.
  final Uint8List? utf8Bytes;

  /// Precomputed flat 3-array snapshot (for example from `GlazeIsolate`).
  final Highlighted? highlighted;

  /// Caller-owned lazy incremental [Highlighter].
  final Highlighter? highlighter;

  /// Caller-owned live [GlazeStreamController].
  final GlazeStreamController? streamController;

  /// Explicit highlighting language.
  final Language? language;

  /// Optional file path used for language detection.
  final String? path;

  /// Optional Markdown fence info string used for language detection.
  final String? fence;

  /// Optional custom language registry.
  final LanguageRegistry? registry;

  /// Optional explicit theme overriding `GlazeTheme.of(context)`.
  final GlazeThemeData? theme;

  /// Whether to render the pinned [GlazeGutter] line-number column.
  final bool showLineNumbers;

  /// When `false` (default), uses `SliverFixedExtentList` for O(1) jumping.
  final bool softWrap;

  /// Whether ASCII spaces between identical foreground-only tokens merge.
  final bool bridgeSpaces;

  /// Optional override enabling or disabling rainbow bracket coloring.
  final bool? rainbowBrackets;

  /// Optional 0-based active line highlighted with `overlays.activeLineColor`.
  final int? activeLine;

  /// Optional search controller providing match highlight overlays.
  final GlazeSearchController? searchController;

  /// Optional selection controller shared with an enclosing
  /// [GlazeVirtualSelectable].
  final GlazeSelectionController? selectionController;

  /// Optional horizontal shift offset shared with [GlazeHorizontalShift].
  final ValueListenable<double>? horizontalOffset;

  /// Optional extra per-line overlays merged with search overlays.
  final List<GlazeLineOverlay>? Function(int line)? overlaysForLine;

  /// Optional callback invoked when a line number in the gutter is tapped.
  final ValueChanged<int>? onLineTap;

  /// Checkpoints caught up per frame when running an internal [Highlighter].
  final int checkpointsPerFrame;

  /// Optional controller receiving resolved `(lineHeight, lineCount)` metrics.
  final GlazeCodeViewController? metricsController;

  @override
  State<SliverGlazeCode> createState() => _SliverGlazeCodeState();
}

class _SliverGlazeCodeState extends State<SliverGlazeCode> {
  Highlighter? _ownedHighlighter;
  GlazeSpanBuilder? _builder;
  GlazeGutterGlyphs? _glyphs;
  var _catchUpScheduled = false;
  var _disposed = false;
  GlazeSearchMatch? _lastSearchMatch;

  @override
  void initState() {
    super.initState();
    _rebuildOwnedHighlighter();
    widget.streamController?.addListener(_onExternalChange);
    widget.searchController?.addListener(_onSearchChanged);
    _lastSearchMatch = widget.searchController?.activeMatch;
  }

  @override
  void didUpdateWidget(SliverGlazeCode oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.streamController, widget.streamController)) {
      oldWidget.streamController?.removeListener(_onExternalChange);
      widget.streamController?.addListener(_onExternalChange);
    }
    if (!identical(oldWidget.searchController, widget.searchController)) {
      oldWidget.searchController?.removeListener(_onSearchChanged);
      widget.searchController?.addListener(_onSearchChanged);
      _lastSearchMatch = widget.searchController?.activeMatch;
    }
    final sourceChanged =
        oldWidget.code != widget.code ||
        !identical(oldWidget.utf8Bytes, widget.utf8Bytes) ||
        !identical(oldWidget.highlighted, widget.highlighted) ||
        !identical(oldWidget.highlighter, widget.highlighter) ||
        !identical(oldWidget.streamController, widget.streamController) ||
        !identical(oldWidget.language, widget.language) ||
        oldWidget.path != widget.path ||
        oldWidget.fence != widget.fence;
    if (sourceChanged) {
      _rebuildOwnedHighlighter();
    }
  }

  void _rebuildOwnedHighlighter() {
    _ownedHighlighter?.dispose();
    _ownedHighlighter = null;
    if (widget.highlighted != null ||
        widget.highlighter != null ||
        widget.streamController != null) {
      return;
    }
    final bytes = widget.utf8Bytes;
    if (bytes != null) {
      final firstLine = _firstLineOfBytes(bytes);
      final lang = resolveGlazeLanguage(
        language: widget.language,
        path: widget.path,
        fence: widget.fence,
        firstLine: firstLine,
        registry: widget.registry,
      );
      _ownedHighlighter = Highlighter.fromUtf8(
        lang,
        bytes,
        registry: widget.registry,
        onCorrected: _handleCorrected,
      );
      _scheduleCatchUp();
      return;
    }
    final code = widget.code ?? '';
    final lang = resolveGlazeLanguage(
      language: widget.language,
      path: widget.path,
      fence: widget.fence,
      firstLine: _firstLineOfString(code),
      registry: widget.registry,
    );
    _ownedHighlighter = Highlighter(
      lang,
      SourceDocument.fromString(code),
      registry: widget.registry,
      onCorrected: _handleCorrected,
    );
    _scheduleCatchUp();
  }

  void _handleCorrected(int _, int _) {
    if (_disposed || !mounted) {
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!_disposed && mounted) {
          setState(() {});
        }
      });
    } else {
      setState(() {});
    }
  }

  void _scheduleCatchUp() {
    final active = _ownedHighlighter;
    if (_disposed || _catchUpScheduled || active == null || active.isCaughtUp) {
      return;
    }
    _catchUpScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _catchUpScheduled = false;
      if (_disposed || !mounted || !identical(active, _ownedHighlighter)) {
        return;
      }
      if (!active.catchUp(widget.checkpointsPerFrame)) {
        _scheduleCatchUp();
      }
    });
  }

  void _onExternalChange() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onSearchChanged() {
    _lastSearchMatch = widget.searchController?.activeMatch;
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _disposed = true;
    widget.streamController?.removeListener(_onExternalChange);
    widget.searchController?.removeListener(_onSearchChanged);
    _ownedHighlighter?.dispose();
    _glyphs?.dispose();
    super.dispose();
  }

  GlazeGutterGlyphs _glyphsFor(GlazeThemeData theme, TextScaler scaler) {
    final g = theme.gutter;
    final current = _glyphs;
    if (current != null &&
        current.matches(
          g.textStyle,
          g.activeTextStyle,
          g.addedColor,
          g.deletedColor,
          scaler,
        )) {
      return current;
    }
    current?.dispose();
    return _glyphs = GlazeGutterGlyphs(
      textStyle: g.textStyle,
      activeTextStyle: g.activeTextStyle,
      addedColor: g.addedColor,
      deletedColor: g.deletedColor,
      scaler: scaler,
    );
  }

  int get _lineCount {
    if (widget.highlighted case final snap?) {
      return snap.lineCount;
    }
    if (widget.highlighter case final h?) {
      return h.lineCount;
    }
    if (widget.streamController case final s?) {
      return s.lineCount;
    }
    return _ownedHighlighter?.lineCount ?? 0;
  }

  String _lineText(int line) {
    if (widget.highlighted case final snap?) {
      return snap.lineText(line);
    }
    if (widget.highlighter case final h?) {
      return h.line(line);
    }
    if (widget.streamController case final s?) {
      return s.highlighter.line(line);
    }
    return _ownedHighlighter!.line(line);
  }

  static double _measureLineHeight(TextStyle style, TextScaler scaler) {
    final painter = TextPainter(
      text: TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final h = painter.height;
    painter.dispose();
    return h;
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme ?? GlazeTheme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final builder = (_builder ??= GlazeSpanBuilder(theme))..updateTheme(theme);

    final lineCount = _lineCount;
    widget.selectionController?.updateSource(
      lineCount: lineCount,
      lineTextOf: _lineText,
    );

    final lineHeight = _measureLineHeight(theme.textStyle, scaler);
    widget.metricsController?._attachMetrics(lineHeight, lineCount);
    final gutter = theme.gutter;
    final glyphs = widget.showLineNumbers ? _glyphsFor(theme, scaler) : null;
    final gutterWidth = glyphs == null
        ? 0.0
        : glyphs.widthForDigits(
            lineCount,
            minWidth: gutter.minWidth,
            horizontalPadding: gutter.horizontalPadding,
          );

    final search = widget.searchController;
    final snap = widget.highlighted;
    final highlighter =
        widget.highlighter ??
        widget.streamController?.highlighter ??
        _ownedHighlighter;
    final shift = widget.horizontalOffset;
    final onTap = widget.onLineTap;

    Widget buildRow(BuildContext context, int index) {
      final text = _lineText(index);
      final searchOverlays = search?.overlaysForLine(index, theme.overlays);
      final extraOverlays = widget.overlaysForLine?.call(index);
      List<GlazeLineOverlay>? mergedOverlays;
      if (searchOverlays != null &&
          searchOverlays.isNotEmpty &&
          extraOverlays != null &&
          extraOverlays.isNotEmpty) {
        mergedOverlays = [...searchOverlays, ...extraOverlays];
      } else if (searchOverlays != null && searchOverlays.isNotEmpty) {
        mergedOverlays = searchOverlays;
      } else {
        mergedOverlays = extraOverlays;
      }

      final span = snap != null
          ? builder.buildHighlightedLine(
              snap,
              index,
              lineText: text,
              baseStyle: theme.textStyle,
              overlays: mergedOverlays,
              bridgeSpaces: widget.bridgeSpaces,
              rainbowBrackets: widget.rainbowBrackets,
            )
          : builder.buildHighlighterLine(
              highlighter!,
              index,
              lineText: text,
              baseStyle: theme.textStyle,
              overlays: mergedOverlays,
              bridgeSpaces: widget.bridgeSpaces,
              rainbowBrackets: widget.rainbowBrackets,
            );

      final isActive =
          widget.activeLine == index || _lastSearchMatch?.line == index;
      Widget codeWidget = GlazeLine(
        span: span,
        lineIndex: index,
        lineLength: text.length,
        softWrap: widget.softWrap,
        overflow: widget.softWrap ? TextOverflow.clip : TextOverflow.visible,
        selectionController: widget.selectionController,
        selectionColor: theme.overlays.selectionColor,
      );
      if (shift != null && !widget.softWrap) {
        codeWidget = GlazeHorizontalShift(offset: shift, child: codeWidget);
      }

      final row = Row(
        crossAxisAlignment: widget.softWrap
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          if (glyphs != null)
            GlazeGutter(
              glyphs: glyphs,
              width: gutterWidth,
              height: lineHeight,
              lineNumber: index + 1,
              backgroundColor: gutter.backgroundColor,
              dividerColor: gutter.dividerColor,
              horizontalPadding: gutter.horizontalPadding,
              active: isActive,
              onLineTap: onTap == null ? null : () => onTap(index),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: codeWidget,
            ),
          ),
        ],
      );
      return isActive
          ? ColoredBox(color: theme.overlays.activeLineColor, child: row)
          : row;
    }

    if (widget.softWrap) {
      return SliverList.builder(
        itemCount: lineCount,
        itemBuilder: buildRow,
      );
    }
    return SliverFixedExtentList.builder(
      itemCount: lineCount,
      itemExtent: lineHeight,
      itemBuilder: buildRow,
    );
  }

  static String? _firstLineOfString(String text) {
    if (text.isEmpty) {
      return null;
    }
    final nl = text.indexOf('\n');
    return nl < 0 ? text : text.substring(0, nl);
  }

  static String? _firstLineOfBytes(Uint8List bytes) {
    final limit = math.min(bytes.length, 256);
    var end = 0;
    while (end < limit && bytes[end] != 0x0A && bytes[end] != 0x0D) {
      if (bytes[end] >= 0x80) {
        return null;
      }
      end++;
    }
    if (end == 0) {
      return null;
    }
    return String.fromCharCodes(bytes, 0, end);
  }
}

/// High-performance virtualized code viewer capable of displaying 100,000+
/// lines with constant mounted widgets, pinned gutters, paint-only horizontal
/// scrolling, search auto-reveal, and full-document selection.
final class GlazeCodeView extends StatefulWidget {
  /// Creates a virtualized code viewer.
  const GlazeCodeView({
    this.code,
    this.utf8Bytes,
    this.highlighted,
    this.highlighter,
    this.streamController,
    this.language,
    this.path,
    this.fence,
    this.registry,
    this.theme,
    this.controller,
    this.searchController,
    this.selectionController,
    this.showLineNumbers = true,
    this.softWrap = false,
    this.selectable = true,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.overlaysForLine,
    this.onLineTap,
    this.checkpointsPerFrame = 8,
    this.metricsController,
    super.key,
  });

  /// Plain string source.
  final String? code;

  /// Pure UTF-8 bytes source indexed without copying.
  final Uint8List? utf8Bytes;

  /// Precomputed flat 3-array snapshot.
  final Highlighted? highlighted;

  /// Caller-owned lazy incremental [Highlighter].
  final Highlighter? highlighter;

  /// Caller-owned live [GlazeStreamController].
  final GlazeStreamController? streamController;

  /// Explicit highlighting language.
  final Language? language;

  /// Optional file path used for language detection.
  final String? path;

  /// Optional Markdown fence info string used for language detection.
  final String? fence;

  /// Optional custom language registry.
  final LanguageRegistry? registry;

  /// Optional explicit theme overriding `GlazeTheme.of(context)`.
  final GlazeThemeData? theme;

  /// Optional imperative controller for scrolling and horizontal panning.
  final GlazeCodeViewController? controller;

  /// Optional search controller for match highlighting and auto-reveal.
  final GlazeSearchController? searchController;

  /// Optional virtual selection controller shared with an external host.
  final GlazeSelectionController? selectionController;

  /// Whether to render the pinned [GlazeGutter] line-number column.
  final bool showLineNumbers;

  /// Whether long lines wrap instead of panning horizontally.
  final bool softWrap;

  /// Whether to wrap the viewport in `SelectionArea` +
  /// [GlazeVirtualSelectable].
  final bool selectable;

  /// Whether ASCII spaces between identical foreground-only tokens merge.
  final bool bridgeSpaces;

  /// Optional override enabling or disabling rainbow bracket coloring.
  final bool? rainbowBrackets;

  /// Optional 0-based active line index.
  final int? activeLine;

  /// Optional extra per-line overlays.
  final List<GlazeLineOverlay>? Function(int line)? overlaysForLine;

  /// Optional callback invoked when a gutter line number is tapped (0-based).
  final ValueChanged<int>? onLineTap;

  /// Checkpoints caught up per frame when running an internal [Highlighter].
  final int checkpointsPerFrame;

  /// Optional controller receiving resolved `(lineHeight, lineCount)` metrics.
  final GlazeCodeViewController? metricsController;

  @override
  State<GlazeCodeView> createState() => _GlazeCodeViewState();
}

class _GlazeCodeViewState extends State<GlazeCodeView> {
  GlazeCodeViewController? _ownedController;
  GlazeSelectionController? _ownedSelection;
  GlazeSearchMatch? _lastMatch;

  GlazeCodeViewController get _viewController =>
      widget.controller ?? (_ownedController ??= GlazeCodeViewController());

  GlazeSelectionController get _selectionController =>
      widget.selectionController ??
      (_ownedSelection ??= GlazeSelectionController(
        lineCount: 0,
        lineTextOf: _emptyLine,
      ));

  static String _emptyLine(int _) => '';

  @override
  void initState() {
    super.initState();
    widget.searchController?.addListener(_handleSearchChanged);
    _lastMatch = widget.searchController?.activeMatch;
  }

  @override
  void didUpdateWidget(GlazeCodeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.searchController, widget.searchController)) {
      oldWidget.searchController?.removeListener(_handleSearchChanged);
      widget.searchController?.addListener(_handleSearchChanged);
      _lastMatch = widget.searchController?.activeMatch;
    }
  }

  void _handleSearchChanged() {
    final match = widget.searchController?.activeMatch;
    if (match != null && match != _lastMatch) {
      _lastMatch = match;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final theme = widget.theme ?? GlazeTheme.of(context);
        final advance = _measureCharAdvance(
          theme.textStyle,
          MediaQuery.textScalerOf(context),
        );
        _viewController
          ..scrollToLine(match.line)
          ..revealColumn(match.start, advance);
      });
    } else {
      _lastMatch = match;
    }
  }

  @override
  void dispose() {
    widget.searchController?.removeListener(_handleSearchChanged);
    _ownedController?.dispose();
    _ownedSelection?.dispose();
    super.dispose();
  }

  static double _measureLineHeight(TextStyle style, TextScaler scaler) {
    final painter = TextPainter(
      text: TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final h = painter.height;
    painter.dispose();
    return h;
  }

  static double _measureCharAdvance(TextStyle style, TextScaler scaler) {
    final painter = TextPainter(
      text: TextSpan(text: '0123456789', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final advance = painter.width / 10;
    painter.dispose();
    return advance;
  }

  int _estimateLineCount() {
    if (widget.highlighted case final snap?) {
      return snap.lineCount;
    }
    if (widget.highlighter case final h?) {
      return h.lineCount;
    }
    if (widget.streamController case final s?) {
      return s.lineCount;
    }
    return 1;
  }

  double _estimateMaxLineWidth(TextStyle style, TextScaler scaler) {
    final advance = _measureCharAdvance(style, scaler);
    var maxChars = 80;
    final snap = widget.highlighted;
    final h = widget.highlighter ?? widget.streamController?.highlighter;
    if (snap != null) {
      final sample = math.min(snap.lineCount, 200);
      for (var i = 0; i < sample; i++) {
        final len = snap.lineEnd(i) - snap.lineStart(i);
        if (len > maxChars) {
          maxChars = len;
        }
      }
    } else if (h != null) {
      final sample = math.min(h.lineCount, 200);
      for (var i = 0; i < sample; i++) {
        final len = h.lineLength(i);
        if (len > maxChars) {
          maxChars = len;
        }
      }
    } else if (widget.code case final code?) {
      var col = 0;
      final limit = math.min(code.length, 16384);
      for (var i = 0; i < limit; i++) {
        if (code.codeUnitAt(i) == 0x0A) {
          if (col > maxChars) {
            maxChars = col;
          }
          col = 0;
        } else {
          col++;
        }
      }
      if (col > maxChars) {
        maxChars = col;
      }
    }
    return maxChars * advance + 24;
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme ?? GlazeTheme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final viewController = _viewController;
    final selectionController = _selectionController;
    final lineHeight = _measureLineHeight(theme.textStyle, scaler);
    final lineCount = _estimateLineCount();
    viewController._attachMetrics(lineHeight, lineCount);

    final gutterWidth = widget.showLineNumbers
        ? math.max<double>(theme.gutter.minWidth, 44)
        : 0.0;

    final sliver = SliverGlazeCode(
      code: widget.code,
      utf8Bytes: widget.utf8Bytes,
      highlighted: widget.highlighted,
      highlighter: widget.highlighter,
      streamController: widget.streamController,
      language: widget.language,
      path: widget.path,
      fence: widget.fence,
      registry: widget.registry,
      theme: theme,
      showLineNumbers: widget.showLineNumbers,
      softWrap: widget.softWrap,
      bridgeSpaces: widget.bridgeSpaces,
      rainbowBrackets: widget.rainbowBrackets,
      activeLine: widget.activeLine,
      searchController: widget.searchController,
      selectionController: widget.selectable ? selectionController : null,
      horizontalOffset: widget.softWrap
          ? null
          : viewController.horizontalOffset,
      overlaysForLine: widget.overlaysForLine,
      onLineTap: widget.onLineTap,
      checkpointsPerFrame: widget.checkpointsPerFrame,
      metricsController: viewController,
    );

    Widget scrollView = CustomScrollView(
      controller: viewController.verticalController,
      slivers: [sliver],
    );

    if (widget.selectable) {
      scrollView = SelectionArea(
        child: GlazeVirtualSelectable(
          controller: selectionController,
          verticalController: viewController.verticalController,
          horizontalController: widget.softWrap
              ? null
              : viewController.horizontalController,
          codeLeft: gutterWidth,
          child: scrollView,
        ),
      );
    }

    if (!widget.softWrap) {
      final contentWidth = _estimateMaxLineWidth(theme.textStyle, scaler);
      scrollView = Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent && event.scrollDelta.dx != 0) {
            final hc = viewController.horizontalController;
            if (hc.hasClients) {
              final pos = hc.position;
              hc.jumpTo(
                (pos.pixels + event.scrollDelta.dx).clamp(
                  pos.minScrollExtent,
                  pos.maxScrollExtent,
                ),
              );
            }
          }
        },
        child: Column(
          children: [
            Expanded(child: scrollView),
            Padding(
              padding: EdgeInsets.only(left: gutterWidth),
              child: Scrollbar(
                controller: viewController.horizontalController,
                thumbVisibility: false,
                child: SingleChildScrollView(
                  controller: viewController.horizontalController,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(width: contentWidth, height: 10),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return ColoredBox(color: theme.backgroundColor, child: scrollView);
  }
}
