/// Reusable virtualized sliver for 100,000+ line code rendering with pinned
/// gutters, diff decorations, rainbow bracket checkpoints, and search overlays.
library;

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/diff.dart';
import 'package:glaze/glaze.dart';

import '../controller/glaze_search_controller.dart';
import '../controller/glaze_stream_controller.dart';
import '../diff/glaze_diff.dart';
import '../internal/bracket_checkpoints.dart';
import '../internal/catch_up.dart';
import '../internal/diff_bracket_depths.dart';
import '../internal/min_width.dart';
import '../internal/text_metrics_cache.dart';
import '../rendering/glaze_gutter.dart';
import '../rendering/glaze_horizontal_shift.dart';
import '../selection/glaze_selection_controller.dart';
import '../span/language_spec.dart';
import '../span/line_overlay.dart';
import '../span/span_builder.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';
import 'glaze_code_view_controller.dart';
import 'glaze_line.dart';
import 'glaze_line_decoration.dart';
import 'glaze_token.dart';
import 'token_tap.dart';

/// Reusable virtualized sliver rendering lines from at most one source:
/// `code`, `utf8Bytes`, `highlighted`, `highlighter`, or `streamController`.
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
    this.dualLineNumbers = false,
    this.showDiffMarks = false,
    this.softWrap = false,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.searchController,
    this.selectionController,
    this.horizontalOffset,
    this.overlaysForLine,
    this.lineDecorationOf,
    this.onLineTap,
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
    this.metricsController,
    this.tabSize = 0,
    this.hasTextOf,
    super.key,
  }) : _diff = null,
       assert(
         (code != null ? 1 : 0) +
                 (utf8Bytes != null ? 1 : 0) +
                 (highlighted != null ? 1 : 0) +
                 (highlighter != null ? 1 : 0) +
                 (streamController != null ? 1 : 0) <=
             1,
         'Provide at most one code source.',
       );

  /// Creates a sliver displaying a parsed [UnifiedDiff] with target-language
  /// syntax highlighting, dual line numbers, `+`/`−` marks, and intraline
  /// overlays.
  ///
  /// When [theme] is omitted, diff row and intraline colors are derived from
  /// the ambient `GlazeTheme.of(context)`.
  SliverGlazeCode.diff(
    UnifiedDiff diff, {
    this.theme,
    this.showLineNumbers = true,
    this.dualLineNumbers = true,
    this.showDiffMarks = true,
    this.softWrap = false,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.searchController,
    this.selectionController,
    this.horizontalOffset,
    this.overlaysForLine,
    this.onLineTap,
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
    this.metricsController,
    this.tabSize = 0,
    this.hasTextOf,
    super.key,
  }) : _diff = diff,
       highlighted = diff.highlighted,
       lineDecorationOf = null,
       code = null,
       utf8Bytes = null,
       highlighter = null,
       streamController = null,
       language = null,
       path = null,
       fence = null,
       registry = null;

  /// Creates a sliver backed by a precomputed [Highlighted] snapshot.
  const SliverGlazeCode.highlighted(
    Highlighted this.highlighted, {
    this.theme,
    this.showLineNumbers = true,
    this.dualLineNumbers = false,
    this.showDiffMarks = false,
    this.softWrap = false,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.searchController,
    this.selectionController,
    this.horizontalOffset,
    this.overlaysForLine,
    this.lineDecorationOf,
    this.onLineTap,
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
    this.metricsController,
    this.tabSize = 0,
    this.hasTextOf,
    super.key,
  }) : _diff = null,
       code = null,
       utf8Bytes = null,
       highlighter = null,
       streamController = null,
       language = null,
       path = null,
       fence = null,
       registry = null;

  /// Creates a sliver backed by a caller-owned [Highlighter].
  const SliverGlazeCode.highlighter(
    Highlighter this.highlighter, {
    this.theme,
    this.showLineNumbers = true,
    this.dualLineNumbers = false,
    this.showDiffMarks = false,
    this.softWrap = false,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.searchController,
    this.selectionController,
    this.horizontalOffset,
    this.overlaysForLine,
    this.lineDecorationOf,
    this.onLineTap,
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
    this.metricsController,
    this.tabSize = 0,
    this.hasTextOf,
    super.key,
  }) : _diff = null,
       code = null,
       utf8Bytes = null,
       highlighted = null,
       streamController = null,
       language = null,
       path = null,
       fence = null,
       registry = null;

  /// Creates a sliver backed by a live [GlazeStreamController].
  const SliverGlazeCode.stream(
    GlazeStreamController this.streamController, {
    this.theme,
    this.showLineNumbers = true,
    this.dualLineNumbers = false,
    this.showDiffMarks = false,
    this.softWrap = false,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.searchController,
    this.selectionController,
    this.horizontalOffset,
    this.overlaysForLine,
    this.lineDecorationOf,
    this.onLineTap,
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
    this.metricsController,
    this.tabSize = 0,
    this.hasTextOf,
    super.key,
  }) : _diff = null,
       code = null,
       utf8Bytes = null,
       highlighted = null,
       highlighter = null,
       language = null,
       path = null,
       fence = null,
       registry = null;

  /// Creates a sliver backed by UTF-8 [utf8Bytes] without copying ASCII text.
  const SliverGlazeCode.utf8(
    Uint8List this.utf8Bytes, {
    this.language,
    this.path,
    this.fence,
    this.registry,
    this.theme,
    this.showLineNumbers = true,
    this.dualLineNumbers = false,
    this.showDiffMarks = false,
    this.softWrap = false,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.searchController,
    this.selectionController,
    this.horizontalOffset,
    this.overlaysForLine,
    this.lineDecorationOf,
    this.onLineTap,
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
    this.metricsController,
    this.tabSize = 0,
    this.hasTextOf,
    super.key,
  }) : _diff = null,
       code = null,
       highlighted = null,
       highlighter = null,
       streamController = null;

  final UnifiedDiff? _diff;

  /// Plain string source.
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

  /// Whether to reserve two line-number columns in the gutter (for diffs).
  final bool dualLineNumbers;

  /// Whether to reserve space for `+`/`−` diff markers in the gutter.
  final bool showDiffMarks;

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
  /// `GlazeVirtualSelectable`.
  final GlazeSelectionController? selectionController;

  /// Optional horizontal shift offset shared with [GlazeHorizontalShift].
  final ValueListenable<double>? horizontalOffset;

  /// Optional extra per-line overlays merged with search overlays.
  final List<GlazeLineOverlay>? Function(int line)? overlaysForLine;

  /// Optional per-line decoration builder for diff fills, dual numbers, and
  /// gutter marks.
  final GlazeLineDecorationBuilder? lineDecorationOf;

  /// Columns from one tab stop to the next; 0 or less, the default, hands tabs
  /// to the paragraph as they are.
  ///
  /// Every column taken or given by the sliver stays one of the source text: a
  /// selection, search matches, overlays and tapped tokens. A copied line has
  /// its tabs.
  final int tabSize;

  /// Whether a line has text to copy; without it every line has.
  ///
  /// Neither a row without text, such as the head of a part of a diff, nor its
  /// line break is selected or copied. It is drawn as any other row. It is
  /// given to the [selectionController] with the rest of the source.
  final bool Function(int line)? hasTextOf;

  /// Optional callback invoked when a line number in the gutter is tapped.
  final ValueChanged<int>? onLineTap;

  /// Optional callback invoked when a token of the code is tapped.
  ///
  /// A drag, a long press, and a tap beside the text do not call it. Each tap
  /// of a double tap does. A tap detector around the view gets the tap too.
  final ValueChanged<GlazeToken>? onTokenTap;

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
  final _metrics = GlazeTextMetricsCache();
  final _brackets = BracketCheckpoints();
  var _catchUpScheduled = false;
  var _bracketCatchUpScheduled = false;
  var _disposed = false;
  GlazeSearchMatch? _lastSearchMatch;
  Highlighter? _bracketSource;
  var _bracketVersion = 0;
  var _bracketCorrections = 0;
  UnifiedDiff? _adapterDiff;
  GlazeThemeData? _adapterTheme;
  GlazeDiffAdapter? _adapter;
  UnifiedDiff? _depthsDiff;
  Int32List? _diffDepths;

  GlazeDiffAdapter? _diffAdapter(GlazeThemeData theme) {
    final diff = widget._diff;
    if (diff == null) {
      _adapterDiff = null;
      _adapterTheme = null;
      _adapter = null;
      return null;
    }
    if (!identical(_adapterDiff, diff) || _adapterTheme != theme) {
      _adapterDiff = diff;
      _adapterTheme = theme;
      _adapter = GlazeDiffAdapter.forTheme(diff, theme);
    }
    return _adapter;
  }

  Int32List _depthsOf(UnifiedDiff diff, GlazeSpanBuilder builder) {
    if (!identical(_depthsDiff, diff)) {
      _depthsDiff = diff;
      _diffDepths = null;
    }
    return _diffDepths ??= diffBracketDepths(diff, builder);
  }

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
        !identical(oldWidget._diff, widget._diff) ||
        !identical(oldWidget.highlighter, widget.highlighter) ||
        !identical(oldWidget.streamController, widget.streamController) ||
        !identical(oldWidget.language, widget.language) ||
        oldWidget.path != widget.path ||
        oldWidget.fence != widget.fence ||
        !identical(oldWidget.registry, widget.registry);
    if (!identical(oldWidget.metricsController, widget.metricsController)) {
      oldWidget.metricsController?.detachRows(_visibleRows);
    }
    if (sourceChanged) {
      _brackets.reset();
      _rebuildOwnedHighlighter();
    } else if (widget.highlighter case final h?) {
      // A caller may have edited the highlighter before rebuilding.
      if (h.version != _bracketVersion) {
        _brackets.reset();
      } else {
        _brackets.resetCursor();
      }
    }
  }

  List<GlazeRowExtent> _visibleRows() {
    final rows = <GlazeRowExtent>[];
    void visit(Element element) {
      final row = element.widget;
      if (row is! GlazeLine) {
        element.visitChildren(visit);
        return;
      }
      final box = element.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) {
        rows.add((
          line: row.lineIndex,
          offset: RenderAbstractViewport.of(box)
              .getOffsetToReveal(box, 0)
              .offset,
          height: box.size.height,
        ));
      }
    }

    // Not `visitChildElements`: the controller may be asked during a build.
    if (mounted) {
      (context as Element).visitChildren(visit);
    }
    return rows..sort((a, b) => a.line - b.line);
  }

  Highlighter? get _activeHighlighter =>
      widget.highlighter ??
      widget.streamController?.highlighter ??
      _ownedHighlighter;

  void _handleStreamEdit(LineEdit edit) {
    _brackets.invalidateFrom(edit.start);
  }

  void _scheduleBracketCatchUp() {
    if (_disposed ||
        _bracketCatchUpScheduled ||
        _brackets.isCompleteFor(_lineCount)) {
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
      final advanced = _brackets.advance(
        builder,
        _lineCount,
        _bracketCheckpointsPerFrame,
        widget.highlighted,
        _activeHighlighter,
      );
      if (advanced) {
        setState(() {});
      }
      if (!_brackets.isCompleteFor(_lineCount)) {
        _scheduleBracketCatchUp();
      }
    });
    SchedulerBinding.instance.ensureVisualUpdate();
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
        utf8Bytes: bytes,
        registry: widget.registry,
      );
      _ownedHighlighter = Highlighter.fromUtf8(
        lang,
        bytes,
        registry: widget.registry,
        onCorrected: _handleCorrected,
      );
      return;
    }
    final code = widget.code ?? '';
    final lang = resolveGlazeLanguage(
      language: widget.language,
      path: widget.path,
      fence: widget.fence,
      source: code,
      registry: widget.registry,
    );
    _ownedHighlighter = Highlighter(
      lang,
      SourceDocument.fromString(code),
      registry: widget.registry,
      onCorrected: _handleCorrected,
    );
  }

  void _handleCorrected(int startLine, int _) {
    if (_disposed || !mounted) {
      return;
    }
    _brackets.invalidateFrom(startLine);
    _bracketCorrections = _ownedHighlighter?.corrections ?? 0;
    _rebuild();
  }

  /// Forgets depths counted from guesses that somebody else, such as a second
  /// view or the caller, has found wrong.
  void _dropStaleBrackets(Highlighter active) {
    if (active.corrections != _bracketCorrections) {
      _brackets.reset();
      _bracketCorrections = active.corrections;
    }
  }

  void _rebuild() {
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
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _runCatchUp(active))
      ..ensureVisualUpdate();
  }

  void _runCatchUp(Highlighter active) {
    _catchUpScheduled = false;
    if (_disposed || !mounted) {
      return;
    }
    if (!identical(active, _activeHighlighter)) {
      _scheduleCatchUp();
      return;
    }
    _dropStaleBrackets(active);
    // Rows are rebuilt for wrong guesses found here. A caller's or a stream's
    // highlighter does not report them to this sliver by itself.
    final prior = active.onCorrected;
    int? correctedFrom;
    active.onCorrected = (start, end) {
      correctedFrom ??= start;
      prior?.call(start, end);
    };
    final bool done;
    try {
      done = catchUpWithinBudget(active, widget.checkpointsPerFrame);
    } finally {
      active.onCorrected = prior;
    }
    if (correctedFrom case final from?) {
      _brackets.invalidateFrom(from);
      _bracketCorrections = active.corrections;
    }
    // One last rebuild covers guesses settled while rows were being built.
    if (done || correctedFrom != null) {
      setState(() {});
    }
    if (!done) {
      _scheduleCatchUp();
    }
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
    widget.metricsController?.detachRows(_visibleRows);
    widget.streamController?.removeListener(_onExternalChange);
    widget.streamController?.document.removeEditListener(_handleStreamEdit);
    widget.searchController?.removeListener(_onSearchChanged);
    _ownedHighlighter?.dispose();
    _glyphs?.dispose();
    super.dispose();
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
      return snap.lineLength(line);
    }
    if (widget.highlighter case final h?) {
      return h.lineLength(line);
    }
    if (widget.streamController case final s?) {
      return s.highlighter.lineLength(line);
    }
    return _ownedHighlighter!.lineLength(line);
  }

  // A row may be tapped before it is rebuilt for a shortened document.
  int _sourceColumn(int line, int drawn) => line < _lineCount
      ? glazeSourceColumn(_lineText(line), drawn, widget.tabSize)
      : drawn;

  void _handleTokenTap(int line, int column) {
    final token = glazeTokenAt(
      line,
      column,
      highlighted: widget.highlighted,
      highlighter: _activeHighlighter,
    );
    if (token != null) {
      widget.onTokenTap?.call(token);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme ?? GlazeTheme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final tabSize = widget.tabSize;
    final cached = _builder;
    final builder = cached != null && cached.tabSize == tabSize
        ? cached
        : GlazeSpanBuilder(theme, tabSize: tabSize);
    _builder = builder..updateTheme(theme);

    final lineCount = _lineCount;
    widget.selectionController?.updateSource(
      lineCount: lineCount,
      lineTextOf: _lineText,
      lineLengthOf: _lineLength,
      hasTextOf: widget.hasTextOf,
    );

    final style = renderedCodeStyle(context, theme.textStyle);
    final lineHeight = _metrics.resolve(style, scaler).lineHeight;
    widget.metricsController?.attachMetrics(lineHeight, lineCount);
    final gutter = theme.gutter;
    final glyphs = widget.showLineNumbers
        ? (_glyphs = GlazeGutterGlyphs.reuseOrCreate(_glyphs, gutter, scaler))
        : null;
    final gutterWidth = glyphs == null
        ? 0.0
        : (glyphs.widthForDigits(
                    widget._diff?.maxLineNumber ?? lineCount,
                    minWidth: gutter.minWidth,
                    horizontalPadding: gutter.horizontalPadding,
                  ) *
                  (widget.dualLineNumbers ? 2 : 1)) +
              (widget.showDiffMarks ? gutter.markWidth : 0);

    final search = widget.searchController;
    final snap = widget.highlighted;
    final highlighter = _activeHighlighter;
    if (snap == null && highlighter != null) {
      // Another highlighter over the same source may lex it differently.
      if (!identical(highlighter, _bracketSource)) {
        _brackets.reset();
        _bracketSource = highlighter;
        _bracketCorrections = highlighter.corrections;
      } else if (widget.highlighter != null &&
          highlighter.version != _bracketVersion) {
        // The caller edited it, and only this sliver is being rebuilt.
        _brackets.reset();
      }
      _bracketVersion = highlighter.version;
      _dropStaleBrackets(highlighter);
      _scheduleCatchUp();
    }
    widget.metricsController?.attachRows(
      widget.softWrap ? _visibleRows : null,
    );
    final shift = widget.horizontalOffset;
    final onTap = widget.onLineTap;
    final adapter = _diffAdapter(theme);
    final decorationOf = adapter != null
        ? adapter.decorationOf
        : widget.lineDecorationOf;
    final onToken = widget.onTokenTap == null ? null : _handleTokenTap;
    final columnOf = tabSize > 0 ? _sourceColumn : null;
    final bracketsEnabled =
        (widget.rainbowBrackets ?? theme.rainbowBrackets != null) &&
        theme.rainbowBrackets != null;
    final diff = widget._diff;
    final diffDepths = bracketsEnabled && diff != null
        ? _depthsOf(diff, builder)
        : null;
    if (bracketsEnabled && diffDepths == null && lineCount > 0) {
      if (_brackets.isFresh && lineCount > 64) {
        _brackets.advance(
          builder,
          lineCount,
          _initialBracketCheckpoints,
          snap,
          highlighter,
        );
      }
      if (!_brackets.isCompleteFor(lineCount)) {
        _scheduleBracketCatchUp();
      }
    }

    Widget buildRow(BuildContext context, int index) {
      final text = _lineText(index);
      final searchOverlays = search?.overlaysForLine(index, theme.overlays);
      final diffOverlays = adapter?.overlaysOf(index);
      final callerOverlays = widget.overlaysForLine?.call(index);
      List<GlazeLineOverlay>? extraOverlays;
      if (diffOverlays != null &&
          diffOverlays.isNotEmpty &&
          callerOverlays != null &&
          callerOverlays.isNotEmpty) {
        extraOverlays = [...diffOverlays, ...callerOverlays];
      } else if (diffOverlays != null && diffOverlays.isNotEmpty) {
        extraOverlays = diffOverlays;
      } else {
        extraOverlays = callerOverlays;
      }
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
        if (diffDepths != null) {
          span = builder.buildHighlightedLine(
            snap!,
            index,
            lineText: text,
            baseStyle: theme.textStyle,
            overlays: mergedOverlays,
            bridgeSpaces: widget.bridgeSpaces,
            rainbowBrackets: widget.rainbowBrackets,
            initialBracketDepth: diffDepths[index],
            // A diff does not show what a closing bracket may belong to.
            allowUnmatchedBrackets: false,
          );
        } else if (_brackets.covers(index)) {
          final startDepth = _brackets.depthBefore(
            builder,
            index,
            snap,
            highlighter,
          );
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
          _brackets.recordCursor(index, built.endBracketDepth);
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

      final decoration = decorationOf?.call(index);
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
        text: tabSize > 0 ? text : null,
        tabSize: tabSize,
      );
      if (onToken != null) {
        codeWidget = GlazeTokenTapTarget(
          line: index,
          onTap: onToken,
          columnOf: columnOf,
          child: codeWidget,
        );
      }
      if (shift != null && !widget.softWrap) {
        codeWidget = GlazeHorizontalShift(offset: shift, child: codeWidget);
      }

      final row = Row(
        // Code is left to right whatever the ambient direction is.
        textDirection: TextDirection.ltr,
        crossAxisAlignment: widget.softWrap
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          if (glyphs != null)
            GlazeGutter(
              glyphs: glyphs,
              width: gutterWidth,
              height: lineHeight,
              // A removed line has no number in the new file.
              lineNumber:
                  decoration?.lineNumber ??
                  (decoration != null &&
                          (!decoration.usesRowNumber ||
                              widget.dualLineNumbers &&
                                  decoration.secondaryLineNumber != null)
                      ? null
                      : index + 1),
              secondaryLineNumber: decoration?.secondaryLineNumber,
              lineIndex: index,
              mark: decoration?.mark,
              markWidth: widget.showDiffMarks ? gutter.markWidth : 0,
              backgroundColor:
                  decoration?.gutterBackgroundColor ?? gutter.backgroundColor,
              dividerColor: gutter.dividerColor,
              horizontalPadding: gutter.horizontalPadding,
              active: isActive,
              onLineIndexTap: onTap,
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: codeWidget,
            ),
          ),
        ],
      );
      final rowColor = isActive
          ? theme.overlays.activeLineColor
          : decoration?.backgroundColor;
      return MinWidthClip(
        minWidth: gutterWidth + 8,
        child: rowColor != null ? ColoredBox(color: rowColor, child: row) : row,
      );
    }

    if (widget.softWrap) {
      return SliverList.builder(itemCount: lineCount, itemBuilder: buildRow);
    }
    return SliverFixedExtentList.builder(
      itemCount: lineCount,
      itemExtent: lineHeight,
      itemBuilder: buildRow,
    );
  }
}
