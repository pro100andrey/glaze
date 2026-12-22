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
  static const _initialBracketCheckpoints = 8;
  static const _bracketCheckpointsPerFrame = 16;

  Highlighter? _ownedHighlighter;
  GlazeSpanBuilder? _builder;
  GlazeGutterGlyphs? _glyphs;
  final _metrics = _TextMetricsCache();
  var _catchUpScheduled = false;
  var _bracketCatchUpScheduled = false;
  var _disposed = false;
  GlazeSearchMatch? _lastSearchMatch;

  // 64-line bracket nesting depth checkpoints (`cp = line >>> 6`).
  var _bracketCheckpoints = Int32List(1);
  var _knownBracketCheckpoints = 1;
  var _bracketCursorLine = 0;
  var _bracketCursorDepth = 0;

  @override
  void initState() {
    super.initState();
    _rebuildOwnedHighlighter();
    widget.streamController?.addListener(_onExternalChange);
    widget.streamController?.document.addEditListener(_handleStreamEdit);
    widget.searchController?.addListener(_onSearchChanged);
    _lastSearchMatch = widget.searchController?.activeMatch;
  }

  @override
  void didUpdateWidget(SliverGlazeCode oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.streamController, widget.streamController)) {
      oldWidget.streamController?.removeListener(_onExternalChange);
      oldWidget.streamController?.document.removeEditListener(
        _handleStreamEdit,
      );
      widget.streamController?.addListener(_onExternalChange);
      widget.streamController?.document.addEditListener(_handleStreamEdit);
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
      _resetBracketCheckpoints();
      _rebuildOwnedHighlighter();
    } else if (!identical(_activeHighlighter, null) &&
        !_activeHighlighter!.isCaughtUp) {
      _scheduleCatchUp();
    }
  }

  Highlighter? get _activeHighlighter =>
      widget.highlighter ??
      widget.streamController?.highlighter ??
      _ownedHighlighter;

  void _resetBracketCheckpoints() {
    _bracketCheckpoints = Int32List(1);
    _knownBracketCheckpoints = 1;
    _bracketCursorLine = 0;
    _bracketCursorDepth = 0;
  }

  void _handleStreamEdit(LineEdit edit) {
    final keep = (edit.start >>> 6) + 1;
    if (keep < _knownBracketCheckpoints) {
      _knownBracketCheckpoints = keep;
    }
    if (_bracketCursorLine > edit.start) {
      _bracketCursorLine = 0;
      _bracketCursorDepth = 0;
    }
  }

  void _ensureCheckpointCapacity(int required) {
    if (_bracketCheckpoints.length >= required) {
      return;
    }
    var nextLen = _bracketCheckpoints.length * 2;
    if (nextLen < required) {
      nextLen = required;
    }
    final grown = Int32List(nextLen)
      ..setRange(0, _knownBracketCheckpoints, _bracketCheckpoints);
    _bracketCheckpoints = grown;
  }

  bool _advanceBracketCheckpoints(
    GlazeSpanBuilder builder,
    int lineCount,
    int maxCheckpoints,
    Highlighted? snap,
    Highlighter? highlighter,
  ) {
    if (lineCount <= 0 || (snap == null && highlighter == null)) {
      return false;
    }
    final totalCheckpoints = ((lineCount - 1) >>> 6) + 1;
    _ensureCheckpointCapacity(totalCheckpoints);
    var advanced = 0;
    while (_knownBracketCheckpoints < totalCheckpoints &&
        advanced < maxCheckpoints) {
      final cp = _knownBracketCheckpoints;
      final startLine = (cp - 1) << 6;
      final endLine = cp << 6;
      var depth = _bracketCheckpoints[cp - 1];
      for (var ln = startLine; ln < endLine; ln++) {
        depth = snap != null
            ? builder.advanceHighlightedBracketDepth(snap, ln, depth)
            : builder.advanceHighlighterBracketDepth(highlighter!, ln, depth);
      }
      _bracketCheckpoints[cp] = depth;
      _knownBracketCheckpoints++;
      advanced++;
    }
    return advanced > 0;
  }

  void _scheduleBracketCatchUp() {
    if (_disposed || _bracketCatchUpScheduled) {
      return;
    }
    final lineCount = _lineCount;
    final totalCheckpoints = lineCount <= 0 ? 1 : ((lineCount - 1) >>> 6) + 1;
    if (_knownBracketCheckpoints >= totalCheckpoints) {
      return;
    }
    _bracketCatchUpScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _bracketCatchUpScheduled = false;
      if (_disposed || !mounted) {
        return;
      }
      final builder = _builder;
      if (builder == null) {
        return;
      }
      final advanced = _advanceBracketCheckpoints(
        builder,
        _lineCount,
        _bracketCheckpointsPerFrame,
        widget.highlighted,
        _activeHighlighter,
      );
      if (advanced) {
        setState(() {});
      }
      final remaining = _lineCount <= 0 ? 1 : ((_lineCount - 1) >>> 6) + 1;
      if (_knownBracketCheckpoints < remaining) {
        _scheduleBracketCatchUp();
      }
    });
  }

  void _rebuildOwnedHighlighter() {
    _ownedHighlighter?.dispose();
    _ownedHighlighter = null;
    if (widget.highlighted != null ||
        widget.highlighter != null ||
        widget.streamController != null) {
      if (widget.highlighted == null &&
          !(_activeHighlighter?.isCaughtUp ?? true)) {
        _scheduleCatchUp();
      }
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

  void _handleCorrected(int startLine, int _) {
    if (_disposed || !mounted) {
      return;
    }
    final keep = (startLine >>> 6) + 1;
    if (keep < _knownBracketCheckpoints) {
      _knownBracketCheckpoints = keep;
    }
    if (_bracketCursorLine > startLine) {
      _bracketCursorLine = 0;
      _bracketCursorDepth = 0;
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
    final active = _activeHighlighter;
    if (_disposed || _catchUpScheduled || active == null || active.isCaughtUp) {
      return;
    }
    _catchUpScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _catchUpScheduled = false;
      if (_disposed || !mounted || !identical(active, _activeHighlighter)) {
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
    widget.streamController?.document.removeEditListener(_handleStreamEdit);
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

  int _lineLength(int line) {
    if (widget.highlighted case final snap?) {
      return snap.lineEnd(line) - snap.lineStart(line);
    }
    if (widget.highlighter case final h?) {
      return h.lineLength(line);
    }
    if (widget.streamController case final s?) {
      return s.highlighter.lineLength(line);
    }
    return _ownedHighlighter!.lineLength(line);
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
      lineLengthOf: _lineLength,
    );

    final lineHeight = _metrics.resolve(theme.textStyle, scaler).lineHeight;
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
    final highlighter = _activeHighlighter;
    final shift = widget.horizontalOffset;
    final onTap = widget.onLineTap;
    final bracketsEnabled =
        (widget.rainbowBrackets ?? theme.rainbowBrackets != null) &&
        theme.rainbowBrackets != null;
    if (bracketsEnabled && lineCount > 0) {
      if (_knownBracketCheckpoints == 1 && lineCount > 64) {
        _advanceBracketCheckpoints(
          builder,
          lineCount,
          _initialBracketCheckpoints,
          snap,
          highlighter,
        );
      }
      final totalCheckpoints = ((lineCount - 1) >>> 6) + 1;
      if (_knownBracketCheckpoints < totalCheckpoints) {
        _scheduleBracketCatchUp();
      }
    }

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

      final TextSpan span;
      if (bracketsEnabled) {
        final cp = index >>> 6;
        final cpStartLine = cp << 6;
        if (cp < _knownBracketCheckpoints) {
          int startDepth;
          int scanFrom;
          if (_bracketCursorLine >= cpStartLine &&
              _bracketCursorLine <= index) {
            startDepth = _bracketCursorDepth;
            scanFrom = _bracketCursorLine;
          } else {
            startDepth = _bracketCheckpoints[cp];
            scanFrom = cpStartLine;
          }
          for (var ln = scanFrom; ln < index; ln++) {
            startDepth = snap != null
                ? builder.advanceHighlightedBracketDepth(snap, ln, startDepth)
                : builder.advanceHighlighterBracketDepth(
                    highlighter!,
                    ln,
                    startDepth,
                  );
          }
          final built = snap != null
              ? builder.buildHighlightedLineWithBrackets(
                  snap,
                  index,
                  lineText: text,
                  baseStyle: theme.textStyle,
                  overlays: mergedOverlays,
                  bridgeSpaces: widget.bridgeSpaces,
                  rainbowBrackets: widget.rainbowBrackets,
                  initialBracketDepth: startDepth,
                )
              : builder.buildHighlighterLineWithBrackets(
                  highlighter!,
                  index,
                  lineText: text,
                  baseStyle: theme.textStyle,
                  overlays: mergedOverlays,
                  bridgeSpaces: widget.bridgeSpaces,
                  rainbowBrackets: widget.rainbowBrackets,
                  initialBracketDepth: startDepth,
                );
          _bracketCursorLine = index + 1;
          _bracketCursorDepth = built.endBracketDepth;
          span = built.span;
        } else {
          span = snap != null
              ? builder.buildHighlightedLine(
                  snap,
                  index,
                  lineText: text,
                  baseStyle: theme.textStyle,
                  overlays: mergedOverlays,
                  bridgeSpaces: widget.bridgeSpaces,
                  rainbowBrackets: widget.rainbowBrackets,
                  allowUnmatchedBrackets: false,
                )
              : builder.buildHighlighterLine(
                  highlighter!,
                  index,
                  lineText: text,
                  baseStyle: theme.textStyle,
                  overlays: mergedOverlays,
                  bridgeSpaces: widget.bridgeSpaces,
                  rainbowBrackets: widget.rainbowBrackets,
                  allowUnmatchedBrackets: false,
                );
        }
      } else {
        span = snap != null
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
      }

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
}

final class _TextMetricsCache {
  TextStyle? _style;
  TextScaler? _scaler;
  double _lineHeight = 0;
  double _charAdvance = 0;

  ({double lineHeight, double charAdvance}) resolve(
    TextStyle style,
    TextScaler scaler,
  ) {
    if (_style == style && _scaler == scaler) {
      return (lineHeight: _lineHeight, charAdvance: _charAdvance);
    }
    final heightPainter = TextPainter(
      text: TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final advancePainter = TextPainter(
      text: TextSpan(text: '0123456789', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    _style = style;
    _scaler = scaler;
    _lineHeight = heightPainter.height;
    _charAdvance = advancePainter.width / 10;
    heightPainter.dispose();
    advancePainter.dispose();
    return (lineHeight: _lineHeight, charAdvance: _charAdvance);
  }
}

String? _firstLineOfString(String text) {
  if (text.isEmpty) {
    return null;
  }
  final nl = text.indexOf('\n');
  return nl < 0 ? text : text.substring(0, nl);
}

String? _firstLineOfBytes(Uint8List bytes) {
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

  @override
  State<GlazeCodeView> createState() => _GlazeCodeViewState();
}

class _GlazeCodeViewState extends State<GlazeCodeView> {
  GlazeCodeViewController? _ownedController;
  GlazeSelectionController? _ownedSelection;
  Highlighter? _ownedHighlighter;
  GlazeGutterGlyphs? _glyphs;
  final _metrics = _TextMetricsCache();
  GlazeSearchMatch? _lastMatch;

  Highlighted? _cachedMaxSnap;
  Highlighter? _cachedMaxHighlighter;
  var _cachedMaxLineCount = -1;
  var _cachedMaxStreamVersion = -1;
  var _cachedMaxChars = 80;

  GlazeCodeViewController get _viewController =>
      widget.controller ?? (_ownedController ??= GlazeCodeViewController());

  GlazeSelectionController get _selectionController =>
      widget.selectionController ??
      (_ownedSelection ??= GlazeSelectionController(
        lineCount: 0,
        lineTextOf: _emptyLine,
      ));

  Highlighter? get _effectiveHighlighter =>
      widget.highlighter ??
      widget.streamController?.highlighter ??
      _ownedHighlighter;

  static String _emptyLine(int _) => '';

  @override
  void initState() {
    super.initState();
    _rebuildOwnedHighlighter();
    widget.streamController?.addListener(_onStreamChanged);
    widget.searchController?.addListener(_handleSearchChanged);
    _lastMatch = widget.searchController?.activeMatch;
  }

  @override
  void didUpdateWidget(GlazeCodeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.streamController, widget.streamController)) {
      oldWidget.streamController?.removeListener(_onStreamChanged);
      widget.streamController?.addListener(_onStreamChanged);
    }
    if (!identical(oldWidget.searchController, widget.searchController)) {
      oldWidget.searchController?.removeListener(_handleSearchChanged);
      widget.searchController?.addListener(_handleSearchChanged);
      _lastMatch = widget.searchController?.activeMatch;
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
      final lang = resolveGlazeLanguage(
        language: widget.language,
        path: widget.path,
        fence: widget.fence,
        firstLine: _firstLineOfBytes(bytes),
        registry: widget.registry,
      );
      _ownedHighlighter = Highlighter.fromUtf8(
        lang,
        bytes,
        registry: widget.registry,
        onCorrected: _handleOwnedCorrected,
      );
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
      onCorrected: _handleOwnedCorrected,
    );
  }

  void _handleOwnedCorrected(int _, int _) {
    if (!mounted) {
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {});
        }
      });
    } else {
      setState(() {});
    }
  }

  void _onStreamChanged() {
    if (mounted) {
      setState(() {});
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
        final advance = _metrics
            .resolve(theme.textStyle, MediaQuery.textScalerOf(context))
            .charAdvance;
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
    widget.streamController?.removeListener(_onStreamChanged);
    widget.searchController?.removeListener(_handleSearchChanged);
    _ownedHighlighter?.dispose();
    _glyphs?.dispose();
    _ownedController?.dispose();
    _ownedSelection?.dispose();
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

  int _resolveLineCount() {
    if (widget.highlighted case final snap?) {
      return snap.lineCount;
    }
    return _effectiveHighlighter?.lineCount ?? 0;
  }

  int _maxCharsFor(int lineCount) {
    final snap = widget.highlighted;
    final h = snap == null ? _effectiveHighlighter : null;
    final streamVersion = widget.streamController?.version ?? -1;
    if (identical(_cachedMaxSnap, snap) &&
        identical(_cachedMaxHighlighter, h) &&
        _cachedMaxLineCount == lineCount &&
        _cachedMaxStreamVersion == streamVersion) {
      return _cachedMaxChars;
    }
    var maxChars = 80;
    if (snap != null) {
      for (var i = 0; i < snap.lineCount; i++) {
        final len = snap.lineEnd(i) - snap.lineStart(i);
        if (len > maxChars) {
          maxChars = len;
        }
      }
    } else if (h != null) {
      for (var i = 0; i < h.lineCount; i++) {
        final len = h.lineLength(i);
        if (len > maxChars) {
          maxChars = len;
        }
      }
    }
    _cachedMaxSnap = snap;
    _cachedMaxHighlighter = h;
    _cachedMaxLineCount = lineCount;
    _cachedMaxStreamVersion = streamVersion;
    return _cachedMaxChars = maxChars;
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme ?? GlazeTheme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final viewController = _viewController;
    final selectionController = _selectionController;
    final metrics = _metrics.resolve(theme.textStyle, scaler);
    final lineHeight = metrics.lineHeight;
    final lineCount = _resolveLineCount();
    viewController._attachMetrics(lineHeight, lineCount);

    final gutterWidth = !widget.showLineNumbers
        ? 0.0
        : _glyphsFor(theme, scaler).widthForDigits(
            lineCount,
            minWidth: theme.gutter.minWidth,
            horizontalPadding: theme.gutter.horizontalPadding,
          );

    final sliver = SliverGlazeCode(
      code: widget.code,
      utf8Bytes: widget.utf8Bytes,
      highlighted: widget.highlighted,
      highlighter: widget.highlighted == null && widget.streamController == null
          ? _effectiveHighlighter
          : null,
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
      final contentWidth = _maxCharsFor(lineCount) * metrics.charAdvance + 24;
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
