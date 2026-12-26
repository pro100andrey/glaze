/// Framed syntax-highlighted code block widget for Markdown fences, cards,
/// and incremental streaming responses.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show
        BoxHitTestResult,
        ContainerBoxParentData,
        ContainerRenderObjectMixin,
        RenderBoxContainerDefaultsMixin,
        RenderProxyBox;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../controller/glaze_stream_controller.dart';
import '../internal/block_selection.dart';
import '../internal/bracket_checkpoints.dart';
import '../internal/catch_up.dart';
import '../internal/code_extent.dart';
import '../internal/min_width.dart';
import '../internal/text_metrics_cache.dart';
import '../rendering/glaze_gutter.dart';
import '../rendering/glaze_horizontal_shift.dart';
import '../selection/glaze_selection_controller.dart';
import '../selection/glaze_virtual_selectable.dart';
import '../span/language_spec.dart';
import '../span/span_builder.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';
import 'glaze_line.dart';
import 'glaze_token.dart';
import 'token_tap.dart';

/// Framed code card with isolated horizontal scrolling, optional pinned line
/// numbers, incremental per-line caching for streams, and an optional header
/// with a dependency-free Copy action.
///
/// Inside a `SelectionArea` the code alone is selectable. A selection copies
/// the source, with its line breaks and tabs, and a line break between the
/// code and selected text above or below it.
final class GlazeCodeBlock extends StatefulWidget {
  /// Creates a framed code block displaying [code] or streaming from
  /// [streamController].
  const GlazeCodeBlock({
    this.code = '',
    this.streamController,
    this.language,
    this.path,
    this.fence,
    this.registry,
    this.theme,
    this.showHeader = true,
    this.headerLabel,
    this.showCopyButton = true,
    this.showLineNumbers = false,
    this.maxLines,
    this.maxHeight,
    this.virtualizeThreshold = 64,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.onLineTap,
    this.onTokenTap,
    this.tabSize = 0,
    super.key,
  }) : assert(maxLines == null || maxLines >= 0, 'maxLines must be >= 0'),
       assert(maxHeight == null || maxHeight > 0, 'maxHeight must be > 0'),
       assert(virtualizeThreshold > 0, 'virtualizeThreshold must be > 0');

  /// Static source text (ignored when [streamController] is provided).
  final String code;

  /// Optional live streaming controller feeding incremental chunks.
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

  /// Whether to render the top header strip.
  final bool showHeader;

  /// Custom label replacing the resolved language name in the header.
  final String? headerLabel;

  /// Whether to display the clipboard copy button inside the header.
  final bool showCopyButton;

  /// Whether to display a pinned [GlazeGutter] line-number column.
  final bool showLineNumbers;

  /// Optional limit on the number of rendered lines.
  final int? maxLines;

  /// Optional maximum height in logical pixels bounding the block card.
  ///
  /// When content exceeds the available height, the code body scrolls
  /// vertically and automatically switches to lazy row virtualization once
  /// the displayed line count reaches [virtualizeThreshold].
  final double? maxHeight;

  /// Minimum displayed line count at which a bounded ([maxHeight] != null)
  /// block switches from eager column layout to a virtualized
  /// [ListView.builder].
  final int virtualizeThreshold;

  /// Whether ASCII spaces between identical foreground-only tokens merge.
  final bool bridgeSpaces;

  /// Optional override enabling or disabling rainbow bracket coloring.
  final bool? rainbowBrackets;

  /// Optional callback invoked when a gutter line number is tapped (0-based).
  final ValueChanged<int>? onLineTap;

  /// Optional callback invoked when a token of the code is tapped.
  ///
  /// A drag, a long press, and a tap beside the text do not call it. Each tap
  /// of a double tap does. A tap detector around the view gets the tap too.
  final ValueChanged<GlazeToken>? onTokenTap;

  /// Columns from one tab stop to the next; 0 or less, the default, hands tabs
  /// to the paragraph as they are.
  ///
  /// The copy button, [onTokenTap] and a selection made with an enclosing
  /// `SelectionArea` keep to the source text: a tab selected in part is copied
  /// as a tab.
  final int tabSize;

  @override
  State<GlazeCodeBlock> createState() => _GlazeCodeBlockState();
}

class _GlazeCodeBlockState extends State<GlazeCodeBlock> {
  final _horizontal = _TrackingScrollController();
  final _vertical = _TrackingScrollController();
  final _horizontalOffset = ValueNotifier<double>(0);
  Drag? _pan;
  final _metrics = GlazeTextMetricsCache();
  final _brackets = BracketCheckpoints();
  final _extent = CodeExtent();
  GlazeSelectionController? _ownedSelection;
  GlazeSpanBuilder? _builder;
  GlazeGutterGlyphs? _glyphs;
  Timer? _copiedTimer;
  var _copied = false;
  Object? _extentSource;
  var _extentLineCount = 0;
  var _catchUpScheduled = false;
  var _bracketCatchUpScheduled = false;
  var _bracketCorrections = 0;
  var _latchedVirtualized = false;
  var _disposed = false;

  String? _cachedCode;
  LanguageRegistry? _cachedRegistry;
  Language? _cachedLanguage;
  Highlighted? _cachedSnapshot;

  // Incremental line-widget cache for live streaming chunks (O(1) per append).
  final _streamCodeRows = <Widget>[];
  final _streamGutterRows = <Widget>[];
  final _streamStartDepths = <int>[];
  final _streamEndDepths = <int>[];
  var _streamDirtyFrom = 0;
  final _codeChunks = <Widget>[];
  final _gutterChunks = <Widget>[];
  GlazeThemeData? _streamTheme;
  Language? _streamLanguage;
  var _streamLineHeight = 0.0;
  var _streamGutterWidth = 0.0;

  /// The glyphs in the cached gutter rows, or null without line numbers. New
  /// glyphs dispose these.
  GlazeGutterGlyphs? _streamGlyphs;
  var _streamBridgeSpaces = true;
  bool? _streamRainbowBrackets;
  var _streamTappable = false;
  var _streamTokenTappable = false;
  var _streamTabSize = 0;
  var _streamSelectable = false;

  @override
  void initState() {
    super.initState();
    _vertical.onDragSettled = _handleDragSettled;
    _horizontal
      ..onDragSettled = _handleDragSettled
      ..addListener(_syncHorizontal);
    widget.streamController?.addListener(_onStreamUpdate);
    widget.streamController?.document.addEditListener(_handleStreamEdit);
  }

  void _handleDragSettled() {
    if (_disposed || !mounted) {
      return;
    }
    final maxHeight = widget.maxHeight;
    final bounded = maxHeight != null && maxHeight.isFinite;
    final want =
        bounded && _currentDisplayLines() >= widget.virtualizeThreshold;
    if (want != _latchedVirtualized &&
        !_vertical.isPointerDragging &&
        !_horizontal.isPointerDragging) {
      SchedulerBinding.instance
        ..addPostFrameCallback((_) {
          if (!_disposed && mounted) {
            setState(() {});
          }
        })
        ..ensureVisualUpdate();
    }
  }

  void _syncHorizontal() {
    if (_horizontal.hasClients) {
      _horizontalOffset.value = _horizontal.currentPixels;
    }
  }

  void _startPan(DragStartDetails details) {
    if (_horizontal.positions.isNotEmpty) {
      _pan = _horizontal.positions.last.drag(details, () => _pan = null);
    }
  }

  GlazeSelectionController get _selectionController =>
      _ownedSelection ??= GlazeSelectionController(
        lineCount: 0,
        lineTextOf: _emptyLine,
      );

  static String _emptyLine(int _) => '';

  String _lineText(int line) =>
      widget.streamController?.highlighter.line(line) ??
      _cachedSnapshot!.lineText(line);

  int _lineLength(int line) =>
      widget.streamController?.highlighter.lineLength(line) ??
      _cachedSnapshot!.lineLength(line);

  int _currentDisplayLines() {
    final total =
        widget.streamController?.lineCount ?? _cachedSnapshot?.lineCount ?? 0;
    return widget.maxLines == null ? total : widget.maxLines!.clamp(0, total);
  }

  @override
  void didUpdateWidget(GlazeCodeBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    final streamChanged = !identical(
      oldWidget.streamController,
      widget.streamController,
    );
    if (streamChanged) {
      oldWidget.streamController?.removeListener(_onStreamUpdate);
      oldWidget.streamController?.document.removeEditListener(
        _handleStreamEdit,
      );
      _resetStreamCache();
      widget.streamController?.addListener(_onStreamUpdate);
      widget.streamController?.document.addEditListener(_handleStreamEdit);
    }
    final sourceChanged =
        streamChanged ||
        oldWidget.code != widget.code ||
        !identical(oldWidget.language, widget.language) ||
        oldWidget.path != widget.path ||
        oldWidget.fence != widget.fence ||
        !identical(oldWidget.registry, widget.registry);
    if (sourceChanged) {
      _brackets.reset();
      _extentSource = null;
      _bracketCorrections = 0;
    } else if (oldWidget.tabSize != widget.tabSize) {
      _extentSource = null;
    }
  }

  void _handleStreamEdit(LineEdit edit) {
    if (edit.start < _streamDirtyFrom) {
      _streamDirtyFrom = edit.start;
    }
    _brackets.invalidateFrom(edit.start);
    final doc = widget.streamController?.document;
    if (doc != null && identical(doc, _extentSource)) {
      if (widget.maxLines != null) {
        _extentSource = null;
        return;
      }
      _extentLineCount = doc.lineCount;
      final kept = _extent.replace(
        edit.start,
        edit.end,
        edit.inserted,
        lengthOf: doc.lineLength,
        isAscii: doc.isAsciiLine,
        textOf: doc.readLine,
      );
      if (!kept) {
        _extentSource = null;
      }
    }
  }

  void _scheduleCatchUp(Highlighter active) {
    if (_disposed || _catchUpScheduled || active.isCaughtUp) {
      return;
    }
    _catchUpScheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _runCatchUp(active))
      ..ensureVisualUpdate();
  }

  void _runCatchUp(Highlighter active) {
    _catchUpScheduled = false;
    if (_disposed || !mounted) {
      return;
    }
    if (!identical(active, widget.streamController?.highlighter)) {
      if (widget.streamController?.highlighter case final next?) {
        _scheduleCatchUp(next);
      }
      return;
    }
    if (active.corrections != _bracketCorrections) {
      _brackets.reset();
      _bracketCorrections = active.corrections;
    }
    final prior = active.onCorrected;
    int? correctedFrom;
    active.onCorrected = (start, end) {
      correctedFrom ??= start;
      prior?.call(start, end);
    };
    final bool done;
    try {
      done = catchUpWithinBudget(active, 8);
    } finally {
      active.onCorrected = prior;
    }
    if (correctedFrom case final from?) {
      _brackets.invalidateFrom(from);
      _bracketCorrections = active.corrections;
    }
    if (done || correctedFrom != null) {
      setState(() {});
    }
    if (!done) {
      _scheduleCatchUp(active);
    }
  }

  void _scheduleBracketCatchUp() {
    final displayLines = _currentDisplayLines();
    if (_disposed ||
        _bracketCatchUpScheduled ||
        _brackets.isCompleteFor(displayLines)) {
      return;
    }
    _bracketCatchUpScheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _bracketCatchUpScheduled = false;
        if (_disposed || !mounted) {
          return;
        }
        final builder = _builder;
        if (builder == null) {
          return;
        }
        final count = _currentDisplayLines();
        final stream = widget.streamController;
        final liveHighlighter = stream?.highlighter;
        final staticSnap = stream == null ? _cachedSnapshot : null;
        final advanced = _brackets.advance(
          builder,
          count,
          16,
          staticSnap,
          liveHighlighter,
        );
        if (advanced) {
          setState(() {});
        }
        if (!_brackets.isCompleteFor(count)) {
          _scheduleBracketCatchUp();
        }
      })
      ..ensureVisualUpdate();
  }

  /// Rows keep this method and not the callback, which is often a new closure
  /// in every build.
  void _handleLineTap(int line) => widget.onLineTap?.call(line);

  int _sourceColumn(int line, int drawn) {
    final stream = widget.streamController;
    // A row may be tapped before it is rebuilt for a shortened stream.
    if (line >= (stream?.lineCount ?? _cachedSnapshot!.lineCount)) {
      return drawn;
    }
    final text =
        stream?.highlighter.line(line) ?? _cachedSnapshot!.lineText(line);
    return glazeSourceColumn(text, drawn, widget.tabSize);
  }

  void _handleTokenTap(int line, int column) {
    final stream = widget.streamController;
    final token = glazeTokenAt(
      line,
      column,
      highlighted: stream == null ? _cachedSnapshot : null,
      highlighter: stream?.highlighter,
    );
    if (token != null) {
      widget.onTokenTap?.call(token);
    }
  }

  /// The row of line [line] showing [span].
  ///
  /// A [blank] row is drawn with a space, or it has nothing to select.
  Widget _codeRow(
    TextSpan span,
    int line,
    double height, {
    required bool blank,
  }) {
    Widget text = Text.rich(
      blank ? TextSpan(text: ' ', style: span.style) : span,
      textDirection: TextDirection.ltr,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.visible,
    );
    if (widget.onTokenTap != null) {
      text = GlazeTokenTapTarget(
        line: line,
        onTap: _handleTokenTap,
        columnOf: widget.tabSize > 0 ? _sourceColumn : null,
        child: text,
      );
    }
    return SizedBox(height: height, child: text);
  }

  void _resetStreamCache() {
    _streamCodeRows.clear();
    _streamGutterRows.clear();
    _streamStartDepths.clear();
    _streamEndDepths.clear();
    _codeChunks.clear();
    _gutterChunks.clear();
    _streamDirtyFrom = 0;
  }

  void _onStreamUpdate() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pan?.cancel();
    _pan = null;
    _copiedTimer?.cancel();
    _horizontal.removeListener(_syncHorizontal);
    widget.streamController?.removeListener(_onStreamUpdate);
    widget.streamController?.document.removeEditListener(_handleStreamEdit);
    _horizontal.dispose();
    _vertical.dispose();
    _horizontalOffset.dispose();
    _ownedSelection?.dispose();
    _glyphs?.dispose();
    super.dispose();
  }

  Future<void> _copy(String source) async {
    await Clipboard.setData(ClipboardData(text: source));
    if (!mounted) {
      return;
    }
    _copiedTimer?.cancel();
    setState(() => _copied = true);
    _copiedTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
  }

  /// Rows per repaint boundary.
  static const _chunkRows = 32;

  /// Groups [rows] into separately painted columns, so a frame repaints only
  /// the group that changed. Groups before row [firstChanged] are reused from
  /// [cache].
  static List<Widget> _chunk(
    List<Widget> rows,
    List<Widget> cache,
    int firstChanged,
  ) {
    var keep = firstChanged ~/ _chunkRows;
    final count = (rows.length + _chunkRows - 1) ~/ _chunkRows;
    if (keep > cache.length) {
      keep = cache.length;
    }
    // A shortened document leaves its last group partial.
    if (keep == count && count > 0 && rows.length % _chunkRows != 0) {
      keep--;
    }
    cache.length = keep < count ? keep : count;
    for (
      var start = cache.length * _chunkRows;
      start < rows.length;
      start += _chunkRows
    ) {
      final end = start + _chunkRows;
      cache.add(
        RepaintBoundary(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: rows.sublist(
              start,
              end < rows.length ? end : rows.length,
            ),
          ),
        ),
      );
    }
    return List<Widget>.of(cache, growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme ?? GlazeTheme.of(context);
    final block = theme.block;
    final scaler = MediaQuery.textScalerOf(context);
    final cached = _builder;
    final builder = cached != null && cached.tabSize == widget.tabSize
        ? cached
        : GlazeSpanBuilder(theme, tabSize: widget.tabSize);
    _builder = builder..updateTheme(theme);

    final stream = widget.streamController;
    final Language language;
    final int totalLines;
    final Highlighter? liveHighlighter;
    final Highlighted? staticSnap;

    if (stream != null) {
      language = stream.language;
      liveHighlighter = stream.highlighter;
      staticSnap = null;
      totalLines = stream.lineCount;
    } else {
      language = resolveGlazeLanguage(
        language: widget.language,
        path: widget.path,
        fence: widget.fence,
        source: widget.code,
        registry: widget.registry,
      );
      if (_cachedCode != widget.code ||
          !identical(_cachedRegistry, widget.registry) ||
          !identical(_cachedLanguage, language)) {
        _cachedCode = widget.code;
        _cachedRegistry = widget.registry;
        _cachedLanguage = language;
        _cachedSnapshot = language.highlight(
          widget.code,
          registry: widget.registry,
        );
      }
      liveHighlighter = null;
      staticSnap = _cachedSnapshot;
      totalLines = staticSnap!.lineCount;
    }

    final displayLines = widget.maxLines == null
        ? totalLines
        : widget.maxLines!.clamp(0, totalLines);

    // Null without a `SelectionArea` around the block.
    final registrar = SelectionContainer.maybeOf(context);
    final selectable = registrar != null;
    final style = renderedCodeStyle(context, theme.textStyle);
    final metrics = _metrics.resolve(style, scaler);
    final lineHeight = metrics.lineHeight;
    final gutter = theme.gutter;
    final glyphs = widget.showLineNumbers
        ? (_glyphs = GlazeGutterGlyphs.reuseOrCreate(_glyphs, gutter, scaler))
        : null;
    final gutterWidth = glyphs == null
        ? 0.0
        : glyphs.widthForDigits(
            totalLines,
            minWidth: gutter.minWidth,
            horizontalPadding: gutter.horizontalPadding,
          );

    final maxHeight = widget.maxHeight;
    final bounded = maxHeight != null && maxHeight.isFinite;
    final wantVirtualized =
        bounded && displayLines >= widget.virtualizeThreshold;
    final activelyDragging =
        _vertical.isPointerDragging || _horizontal.isPointerDragging;
    final virtualized =
        bounded && (activelyDragging ? _latchedVirtualized : wantVirtualized);
    _latchedVirtualized = virtualized;

    final Widget body;
    if (virtualized) {
      final extentSource = staticSnap ?? stream!.document;
      if (!identical(extentSource, _extentSource) ||
          displayLines != _extentLineCount) {
        _extentSource = extentSource;
        _extentLineCount = displayLines;
        _extent.tabSize = widget.tabSize;
        _extent.rescan(
          displayLines,
          lengthOf: staticSnap?.lineLength ?? liveHighlighter!.lineLength,
          isAscii: staticSnap?.isAsciiLine ?? liveHighlighter!.isAsciiLine,
          textOf: _lineText,
        );
      }
      final contentWidth =
          _extent.width(
            charAdvance: metrics.charAdvance,
            style: style,
            scaler: scaler,
            textOf: _lineText,
          ) +
          block.padding.horizontal +
          24;

      if (liveHighlighter != null) {
        if (liveHighlighter.corrections != _bracketCorrections) {
          _brackets.reset();
          _bracketCorrections = liveHighlighter.corrections;
        }
        _scheduleCatchUp(liveHighlighter);
      }

      final bracketsEnabled =
          (widget.rainbowBrackets ?? theme.rainbowBrackets != null) &&
          theme.rainbowBrackets != null;
      if (bracketsEnabled && displayLines > 0) {
        if (_brackets.isFresh && displayLines > 64) {
          _brackets.advance(
            builder,
            displayLines,
            8,
            staticSnap,
            liveHighlighter,
          );
        }
        if (!_brackets.isCompleteFor(displayLines)) {
          _scheduleBracketCatchUp();
        }
      }

      final sel = selectable
          ? (_selectionController..updateSource(
              lineCount: displayLines,
              lineTextOf: _lineText,
              lineLengthOf: _lineLength,
            ))
          : null;
      final onToken = widget.onTokenTap == null ? null : _handleTokenTap;
      final columnOf = widget.tabSize > 0 ? _sourceColumn : null;
      final onLineTap = widget.onLineTap == null ? null : _handleLineTap;

      Widget verticalList = ListView.builder(
        controller: _vertical,
        itemExtent: lineHeight,
        itemCount: displayLines,
        padding: EdgeInsets.only(
          top: block.padding.top,
          bottom: block.padding.bottom,
        ),
        itemBuilder: (context, index) {
          final text = _lineText(index);
          final TextSpan span;
          if (bracketsEnabled) {
            if (_brackets.covers(index)) {
              final startDepth = _brackets.depthBefore(
                builder,
                index,
                staticSnap,
                liveHighlighter,
              );
              final built = staticSnap != null
                  ? builder.buildHighlightedLineWithBrackets(
                      staticSnap,
                      index,
                      lineText: text,
                      baseStyle: theme.textStyle,
                      bridgeSpaces: widget.bridgeSpaces,
                      rainbowBrackets: widget.rainbowBrackets,
                      initialBracketDepth: startDepth,
                    )
                  : builder.buildHighlighterLineWithBrackets(
                      liveHighlighter!,
                      index,
                      lineText: text,
                      baseStyle: theme.textStyle,
                      bridgeSpaces: widget.bridgeSpaces,
                      rainbowBrackets: widget.rainbowBrackets,
                      initialBracketDepth: startDepth,
                    );
              _brackets.recordCursor(index, built.endBracketDepth);
              span = built.span;
            } else {
              span = staticSnap != null
                  ? builder.buildHighlightedLine(
                      staticSnap,
                      index,
                      lineText: text,
                      baseStyle: theme.textStyle,
                      bridgeSpaces: widget.bridgeSpaces,
                      rainbowBrackets: widget.rainbowBrackets,
                      allowUnmatchedBrackets: false,
                    )
                  : builder.buildHighlighterLine(
                      liveHighlighter!,
                      index,
                      lineText: text,
                      baseStyle: theme.textStyle,
                      bridgeSpaces: widget.bridgeSpaces,
                      rainbowBrackets: widget.rainbowBrackets,
                      allowUnmatchedBrackets: false,
                    );
            }
          } else {
            span = staticSnap != null
                ? builder.buildHighlightedLine(
                    staticSnap,
                    index,
                    lineText: text,
                    baseStyle: theme.textStyle,
                    bridgeSpaces: widget.bridgeSpaces,
                    rainbowBrackets: widget.rainbowBrackets,
                  )
                : builder.buildHighlighterLine(
                    liveHighlighter!,
                    index,
                    lineText: text,
                    baseStyle: theme.textStyle,
                    bridgeSpaces: widget.bridgeSpaces,
                    rainbowBrackets: widget.rainbowBrackets,
                  );
          }

          Widget codeWidget = GlazeLine(
            span: span,
            lineIndex: index,
            lineLength: text.length,
            selectionController: sel,
            selectionColor: theme.overlays.selectionColor,
            text: widget.tabSize > 0 ? text : null,
            tabSize: widget.tabSize,
          );
          if (onToken != null) {
            codeWidget = GlazeTokenTapTarget(
              line: index,
              onTap: onToken,
              columnOf: columnOf,
              child: codeWidget,
            );
          }
          final shiftedCode = GlazeHorizontalShift(
            offset: _horizontalOffset,
            child: SizedBox(height: lineHeight, child: codeWidget),
          );
          return MinWidthClip(
            minWidth: gutterWidth + block.padding.horizontal,
            child: Row(
              textDirection: TextDirection.ltr,
              children: [
                if (glyphs != null)
                  GlazeGutter(
                    glyphs: glyphs,
                    width: gutterWidth,
                    height: lineHeight,
                    lineNumber: index + 1,
                    lineIndex: index,
                    backgroundColor: gutter.backgroundColor,
                    dividerColor: gutter.dividerColor,
                    horizontalPadding: gutter.horizontalPadding,
                    onLineIndexTap: onLineTap,
                  ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(left: block.padding.left),
                    child: shiftedCode,
                  ),
                ),
              ],
            ),
          );
        },
      );

      if (registrar != null) {
        verticalList = GlazeBlockEdges(
          parent: registrar,
          child: GlazeVirtualSelectable(
            controller: sel!,
            verticalController: _vertical,
            horizontalController: _horizontal,
            codeLeft: gutterWidth + block.padding.left,
            child: verticalList,
          ),
        );
      }

      final virtualColumn = Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent && event.scrollDelta.dx != 0) {
            if (_horizontal.positions.isNotEmpty) {
              final pos = _horizontal.positions.last;
              pos.jumpTo(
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
            Expanded(
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  verticalList,
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      supportedDevices: const {PointerDeviceKind.touch},
                      excludeFromSemantics: true,
                      onHorizontalDragStart: _startPan,
                      onHorizontalDragUpdate: (details) =>
                          _pan?.update(details),
                      onHorizontalDragEnd: (details) => _pan?.end(details),
                      onHorizontalDragCancel: () => _pan?.cancel(),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.only(left: gutterWidth),
              child: RawScrollbar(
                controller: _horizontal,
                thumbVisibility: false,
                thickness: 6,
                radius: const Radius.circular(3),
                thumbColor: gutter.dividerColor,
                child: NotificationListener<ScrollMetricsNotification>(
                  onNotification: (_) {
                    _syncHorizontal();
                    return false;
                  },
                  child: SingleChildScrollView(
                    controller: _horizontal,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(width: contentWidth, height: 10),
                  ),
                ),
              ),
            ),
          ],
        ),
      );

      final intrinsicHeight =
          displayLines * lineHeight + block.padding.vertical + 10;
      body = Directionality(
        textDirection: TextDirection.ltr,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: intrinsicHeight),
          child: _VirtualBodyBox(
            intrinsicWidth: gutterWidth + contentWidth,
            intrinsicHeight: intrinsicHeight,
            child: virtualColumn,
          ),
        ),
      );
    } else {
      final List<Widget> codeRows;
      final List<Widget> gutterRows;

      if (liveHighlighter != null) {
        if (_streamTheme != theme ||
            !identical(_streamLanguage, language) ||
            _streamLineHeight != lineHeight ||
            _streamGutterWidth != gutterWidth ||
            !identical(_streamGlyphs, glyphs) ||
            _streamBridgeSpaces != widget.bridgeSpaces ||
            _streamRainbowBrackets != widget.rainbowBrackets ||
            _streamTappable != (widget.onLineTap != null) ||
            _streamTokenTappable != (widget.onTokenTap != null) ||
            _streamTabSize != widget.tabSize ||
            _streamSelectable != selectable) {
          _resetStreamCache();
          _streamTheme = theme;
          _streamLanguage = language;
          _streamLineHeight = lineHeight;
          _streamGutterWidth = gutterWidth;
          _streamGlyphs = glyphs;
          _streamBridgeSpaces = widget.bridgeSpaces;
          _streamRainbowBrackets = widget.rainbowBrackets;
          _streamTappable = widget.onLineTap != null;
          _streamTokenTappable = widget.onTokenTap != null;
          _streamTabSize = widget.tabSize;
          _streamSelectable = selectable;
        }
        if (_streamCodeRows.length > displayLines) {
          _streamCodeRows.length = displayLines;
          _streamStartDepths.length = displayLines;
          _streamEndDepths.length = displayLines;
          if (_streamGutterRows.length > displayLines) {
            _streamGutterRows.length = displayLines;
          }
        }
        // Rows before the first edited line are not even looked at.
        final from = _streamDirtyFrom < _streamCodeRows.length
            ? _streamDirtyFrom
            : _streamCodeRows.length;
        var firstChanged = _streamCodeRows.length;
        var depth = from == 0 ? 0 : _streamEndDepths[from - 1];
        for (var i = from; i < displayLines; i++) {
          if (i < _streamDirtyFrom &&
              i < _streamCodeRows.length &&
              _streamStartDepths[i] == depth) {
            depth = _streamEndDepths[i];
            continue;
          }
          if (i < firstChanged) {
            firstChanged = i;
          }
          final lineText = liveHighlighter.line(i);
          final built = builder.buildHighlighterLineWithBrackets(
            liveHighlighter,
            i,
            lineText: lineText,
            baseStyle: theme.textStyle,
            bridgeSpaces: widget.bridgeSpaces,
            rainbowBrackets: widget.rainbowBrackets,
            initialBracketDepth: depth,
          );
          final codeRow = _codeRow(
            built.span,
            i,
            lineHeight,
            blank: selectable && lineText.isEmpty,
          );
          if (i < _streamCodeRows.length) {
            _streamCodeRows[i] = codeRow;
            _streamStartDepths[i] = depth;
            _streamEndDepths[i] = built.endBracketDepth;
          } else {
            _streamCodeRows.add(codeRow);
            _streamStartDepths.add(depth);
            _streamEndDepths.add(built.endBracketDepth);
          }
          if (glyphs != null) {
            final gutterRow = GlazeGutter(
              glyphs: glyphs,
              width: gutterWidth,
              height: lineHeight,
              lineNumber: i + 1,
              lineIndex: i,
              backgroundColor: gutter.backgroundColor,
              dividerColor: gutter.dividerColor,
              horizontalPadding: gutter.horizontalPadding,
              onLineIndexTap: widget.onLineTap == null ? null : _handleLineTap,
            );
            if (i < _streamGutterRows.length) {
              _streamGutterRows[i] = gutterRow;
            } else {
              _streamGutterRows.add(gutterRow);
            }
          }
          depth = built.endBracketDepth;
        }
        _streamDirtyFrom = displayLines;
        codeRows = _chunk(_streamCodeRows, _codeChunks, firstChanged);
        gutterRows = glyphs == null
            ? const []
            : _chunk(_streamGutterRows, _gutterChunks, firstChanged);
      } else {
        codeRows = <Widget>[];
        gutterRows = <Widget>[];
        var depth = 0;
        for (var i = 0; i < displayLines; i++) {
          final lineText = staticSnap!.lineText(i);
          final built = builder.buildHighlightedLineWithBrackets(
            staticSnap,
            i,
            lineText: lineText,
            baseStyle: theme.textStyle,
            bridgeSpaces: widget.bridgeSpaces,
            rainbowBrackets: widget.rainbowBrackets,
            initialBracketDepth: depth,
          );
          depth = built.endBracketDepth;
          codeRows.add(
            _codeRow(
              built.span,
              i,
              lineHeight,
              blank: selectable && lineText.isEmpty,
            ),
          );
          if (glyphs != null) {
            gutterRows.add(
              GlazeGutter(
                glyphs: glyphs,
                width: gutterWidth,
                height: lineHeight,
                lineNumber: i + 1,
                lineIndex: i,
                backgroundColor: gutter.backgroundColor,
                dividerColor: gutter.dividerColor,
                horizontalPadding: gutter.horizontalPadding,
                onLineIndexTap: widget.onLineTap == null
                    ? null
                    : _handleLineTap,
              ),
            );
          }
        }
      }

      Widget lines = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: liveHighlighter == null ? _chunk(codeRows, [], 0) : codeRows,
      );
      if (selectable) {
        lines = GlazeBlockLines(
          highlighted: staticSnap,
          highlighter: liveHighlighter,
          lineCount: displayLines,
          lineHeight: lineHeight,
          tabSize: widget.tabSize,
          child: lines,
        );
      }
      Widget code = SingleChildScrollView(
        controller: _horizontal,
        scrollDirection: Axis.horizontal,
        padding: block.padding,
        child: lines,
      );
      if (registrar != null) {
        code = GlazeBlockEdges(parent: registrar, child: code);
      }

      final rows = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (glyphs != null)
            Padding(
              padding: EdgeInsets.only(
                top: block.padding.top,
                bottom: block.padding.bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: liveHighlighter == null
                    ? _chunk(gutterRows, [], 0)
                    : gutterRows,
              ),
            ),
          Expanded(child: code),
        ],
      );

      // Code is left to right whatever the ambient direction is.
      body = Directionality(
        textDirection: TextDirection.ltr,
        child: MinWidthClip(
          minWidth: gutterWidth + block.padding.horizontal,
          child: rows,
        ),
      );
    }

    Widget? header;
    if (widget.showHeader) {
      header = DecoratedBox(
        decoration: BoxDecoration(
          color: block.headerBackgroundColor,
          border: Border(bottom: BorderSide(color: block.borderColor)),
        ),
        child: Padding(
          padding: block.headerPadding,
          child: MinWidthClip(
            minWidth: _copied ? 96 : 24,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.headerLabel ?? language.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: block.headerTextStyle,
                  ),
                ),
                if (widget.showCopyButton)
                  _CopyButton(
                    copied: _copied,
                    color: block.iconColor,
                    textStyle: block.headerTextStyle,
                    onTap: () => unawaited(_copy(stream?.text ?? widget.code)),
                  ),
              ],
            ),
          ),
        ),
      );
      if (selectable) {
        header = SelectionContainer.disabled(child: header);
      }
    }
    final card = DecoratedBox(
      // Over the child, whose backgrounds reach the edges.
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.all(color: block.borderColor),
        borderRadius: block.borderRadius,
      ),
      child: ClipRRect(
        borderRadius: block.borderRadius,
        child: bounded
            ? _BoundedBlockLayout(
                hasHeader: header != null,
                children: [
                  ?header,
                  if (virtualized)
                    body
                  else
                    SingleChildScrollView(
                      controller: _vertical,
                      child: body,
                    ),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [?header, body],
              ),
      ),
    );
    final decorated = DecoratedBox(
      decoration: BoxDecoration(
        color: block.backgroundColor,
        borderRadius: block.borderRadius,
      ),
      child: card,
    );
    return bounded
        ? ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: decorated,
          )
        : decorated;
  }
}

final class _CopyButton extends StatefulWidget {
  const _CopyButton({
    required this.copied,
    required this.color,
    required this.textStyle,
    required this.onTap,
  });

  final bool copied;
  final Color color;
  final TextStyle textStyle;
  final VoidCallback onTap;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  var _focusVisible = false;

  late final _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) => widget.onTap(),
    ),
    ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
      onInvoke: (_) => widget.onTap(),
    ),
  };

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
    actions: _actions,
    mouseCursor: SystemMouseCursors.click,
    onShowFocusHighlight: (visible) => setState(() => _focusVisible = visible),
    child: Semantics(
      button: true,
      label: widget.copied ? 'Copied' : 'Copy code',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: _focusVisible ? Border.all(color: widget.color) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CustomPaint(
                size: const Size.square(14),
                painter: widget.copied
                    ? _CheckIconPainter(widget.color)
                    : _CopyIconPainter(widget.color),
              ),
              if (widget.copied) ...[
                const SizedBox(width: 4),
                Text('Copied', style: widget.textStyle),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

final class _CopyIconPainter extends CustomPainter {
  const _CopyIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(4.5, 4.5, size.width - 5.5, size.height - 5.5),
          const Radius.circular(1.5),
        ),
        paint,
      )
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(1.5, 1.5, size.width - 6, size.height - 6),
          const Radius.circular(1.5),
        ),
        paint,
      );
  }

  @override
  bool shouldRepaint(_CopyIconPainter oldDelegate) =>
      oldDelegate.color != color;
}

final class _CheckIconPainter extends CustomPainter {
  const _CheckIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(2.5, size.height * 0.55)
      ..lineTo(size.width * 0.42, size.height * 0.78)
      ..lineTo(size.width - 2.0, size.height * 0.25);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_CheckIconPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Preserves scroll offset and pointer-drag state across transitions between
/// eager and virtualized scroll views sharing the same controller instance.
final class _TrackingScrollController extends ScrollController {
  VoidCallback? onDragSettled;
  var _lastPixels = 0.0;

  @override
  double get initialScrollOffset => _lastPixels;

  double get currentPixels =>
      positions.isEmpty ? _lastPixels : positions.last.pixels;

  bool get isPointerDragging => positions.any(
    (p) => p is _TrackingScrollPosition && p.isPointerDragging,
  );

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _TrackingScrollPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    onDragEnded: () => onDragSettled?.call(),
  );

  @override
  void attach(ScrollPosition position) {
    super.attach(position);
    position.addListener(_record);
  }

  @override
  void detach(ScrollPosition position) {
    position.removeListener(_record);
    super.detach(position);
  }

  void _record() {
    if (positions.isNotEmpty) {
      _lastPixels = positions.last.pixels;
    }
  }
}

final class _TrackingScrollPosition extends ScrollPositionWithSingleContext {
  _TrackingScrollPosition({
    required super.physics,
    required super.context,
    required super.initialPixels,
    required super.keepScrollOffset,
    required super.oldPosition,
    required this.onDragEnded,
  });

  final VoidCallback onDragEnded;
  var isPointerDragging = false;

  @override
  Drag drag(DragStartDetails details, VoidCallback dragCancelCallback) {
    isPointerDragging = true;
    return super.drag(details, () {
      isPointerDragging = false;
      dragCancelCallback();
      onDragEnded();
    });
  }

  @override
  void goBallistic(double velocity) {
    final wasDragging = isPointerDragging;
    isPointerDragging = false;
    super.goBallistic(velocity);
    if (wasDragging) {
      onDragEnded();
    }
  }

  @override
  void goIdle() {
    final wasDragging = isPointerDragging;
    isPointerDragging = false;
    super.goIdle();
    if (wasDragging) {
      onDragEnded();
    }
  }
}

/// Lays out an optional header and bounded code body without triggering
/// `RenderFlex` overflow when `maxHeight` is smaller than the header height.
final class _BoundedBlockLayout extends MultiChildRenderObjectWidget {
  const _BoundedBlockLayout({
    required this.hasHeader,
    required super.children,
  });

  final bool hasHeader;

  @override
  _RenderBoundedBlockLayout createRenderObject(BuildContext context) =>
      _RenderBoundedBlockLayout(hasHeader);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderBoundedBlockLayout renderObject,
  ) {
    renderObject.hasHeader = hasHeader;
  }
}

final class _BlockSlotParentData extends ContainerBoxParentData<RenderBox> {}

final class _RenderBoundedBlockLayout extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BlockSlotParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BlockSlotParentData> {
  _RenderBoundedBlockLayout(this._hasHeader);

  bool _hasHeader;

  bool get hasHeader => _hasHeader;

  set hasHeader(bool value) {
    if (_hasHeader == value) {
      return;
    }
    _hasHeader = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BlockSlotParentData) {
      child.parentData = _BlockSlotParentData();
    }
  }

  (RenderBox?, RenderBox) _slots() {
    final first = firstChild!;
    if (_hasHeader) {
      return (first, childAfter(first)!);
    }
    return (null, first);
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    final (header, body) = _slots();
    final hw = header?.getMinIntrinsicWidth(double.infinity) ?? 0.0;
    return math.max(hw, body.getMinIntrinsicWidth(height));
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final (header, body) = _slots();
    final hw = header?.getMaxIntrinsicWidth(double.infinity) ?? 0.0;
    return math.max(hw, body.getMaxIntrinsicWidth(height));
  }

  @override
  double computeMinIntrinsicHeight(double width) {
    final (header, body) = _slots();
    final hh = header?.getMinIntrinsicHeight(width) ?? 0.0;
    return hh + body.getMinIntrinsicHeight(width);
  }

  @override
  double computeMaxIntrinsicHeight(double width) {
    final (header, body) = _slots();
    final hh = header?.getMaxIntrinsicHeight(width) ?? 0.0;
    return hh + body.getMaxIntrinsicHeight(width);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final (header, body) = _slots();
    final width = constraints.maxWidth;
    final headerH = header == null
        ? 0.0
        : header
              .getDryLayout(BoxConstraints(minWidth: width, maxWidth: width))
              .height;
    final headerShown = math.min(headerH, constraints.maxHeight);
    final remaining = math.max<double>(0, constraints.maxHeight - headerH);
    final bodyH = body
        .getDryLayout(
          BoxConstraints(
            minWidth: width,
            maxWidth: width,
            maxHeight: remaining,
          ),
        )
        .height;
    return constraints.constrain(Size(width, headerShown + bodyH));
  }

  @override
  void performLayout() {
    final (header, body) = _slots();
    final width = constraints.maxWidth;
    var headerH = 0.0;
    if (header != null) {
      header.layout(
        BoxConstraints(minWidth: width, maxWidth: width),
        parentUsesSize: true,
      );
      (header.parentData! as _BlockSlotParentData).offset = Offset.zero;
      headerH = header.size.height;
    }
    final headerShown = math.min(headerH, constraints.maxHeight);
    final remaining = math.max<double>(0, constraints.maxHeight - headerH);
    body.layout(
      BoxConstraints(minWidth: width, maxWidth: width, maxHeight: remaining),
      parentUsesSize: true,
    );
    (body.parentData! as _BlockSlotParentData).offset = Offset(0, headerShown);
    size = constraints.constrain(Size(width, headerShown + body.size.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.height <= 0) {
      return;
    }
    final (header, body) = _slots();
    if (header != null) {
      context.paintChild(header, offset);
    }
    if (body.size.height > 0) {
      final data = body.parentData! as _BlockSlotParentData;
      context.paintChild(body, offset + data.offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final (header, body) = _slots();
    if (body.size.height > 0) {
      final data = body.parentData! as _BlockSlotParentData;
      if (result.addWithPaintOffset(
        offset: data.offset,
        position: position,
        hitTest: (r, p) => body.hitTest(r, position: p),
      )) {
        return true;
      }
    }
    if (header != null && size.height > 0) {
      return header.hitTest(result, position: position);
    }
    return false;
  }
}

/// Supplies O(1) intrinsic and dry-layout dimensions above a virtualized
/// [ListView.builder] so dialogs such as `AlertDialog` can measure the block.
final class _VirtualBodyBox extends SingleChildRenderObjectWidget {
  const _VirtualBodyBox({
    required this.intrinsicWidth,
    required this.intrinsicHeight,
    required super.child,
  });

  final double intrinsicWidth;
  final double intrinsicHeight;

  @override
  _RenderVirtualBodyBox createRenderObject(BuildContext context) =>
      _RenderVirtualBodyBox(intrinsicWidth, intrinsicHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderVirtualBodyBox renderObject,
  ) {
    renderObject.update(intrinsicWidth, intrinsicHeight);
  }
}

final class _RenderVirtualBodyBox extends RenderProxyBox {
  _RenderVirtualBodyBox(this._intrinsicWidth, this._intrinsicHeight);

  double _intrinsicWidth;
  double _intrinsicHeight;

  void update(double width, double height) {
    if (_intrinsicWidth == width && _intrinsicHeight == height) {
      return;
    }
    _intrinsicWidth = width;
    _intrinsicHeight = height;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) => _intrinsicWidth;

  @override
  double computeMaxIntrinsicWidth(double height) => _intrinsicWidth;

  @override
  double computeMinIntrinsicHeight(double width) => _intrinsicHeight;

  @override
  double computeMaxIntrinsicHeight(double width) => _intrinsicHeight;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(Size(_intrinsicWidth, _intrinsicHeight));
}
