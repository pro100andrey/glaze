/// Virtualized code viewer widget built for 100,000+ line files using only
/// `package:flutter/widgets.dart` (`RawScrollbar`, zero `material_ui` import).
library;

import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';
import 'package:material_ui/material_ui.dart'
    show MaterialLocalizations, SelectionArea;

import '../controller/glaze_search_controller.dart';
import '../controller/glaze_stream_controller.dart';
import '../internal/text_metrics_cache.dart';
import '../rendering/glaze_gutter.dart';
import '../selection/glaze_selection_controller.dart';
import '../selection/glaze_virtual_selectable.dart';
import '../span/language_spec.dart';
import '../span/line_overlay.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';
import 'glaze_code_view_controller.dart';
import 'glaze_line_decoration.dart';
import 'sliver_glaze_code.dart';

/// High-performance virtualized code viewer capable of displaying 100,000+
/// lines with constant mounted widgets, pinned gutters, paint-only horizontal
/// scrolling, search auto-reveal, diff line decorations, and full-document
/// selection.
final class GlazeCodeView extends StatefulWidget {
  /// Creates a virtualized code viewer accepting at most one code source.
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
    this.dualLineNumbers = false,
    this.showDiffMarks = false,
    this.softWrap = false,
    this.selectable = true,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.overlaysForLine,
    this.lineDecorationOf,
    this.onLineTap,
    this.checkpointsPerFrame = 8,
    super.key,
  }) : assert(
         (code != null ? 1 : 0) +
                 (utf8Bytes != null ? 1 : 0) +
                 (highlighted != null ? 1 : 0) +
                 (highlighter != null ? 1 : 0) +
                 (streamController != null ? 1 : 0) <=
             1,
         'Provide at most one code source.',
       );

  /// Creates a viewer displaying a precomputed [Highlighted] snapshot.
  const GlazeCodeView.highlighted(
    Highlighted this.highlighted, {
    this.theme,
    this.controller,
    this.searchController,
    this.selectionController,
    this.showLineNumbers = true,
    this.dualLineNumbers = false,
    this.showDiffMarks = false,
    this.softWrap = false,
    this.selectable = true,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.overlaysForLine,
    this.lineDecorationOf,
    this.onLineTap,
    this.checkpointsPerFrame = 8,
    super.key,
  }) : code = null,
       utf8Bytes = null,
       highlighter = null,
       streamController = null,
       language = null,
       path = null,
       fence = null,
       registry = null;

  /// Creates a viewer displaying a caller-owned [Highlighter].
  const GlazeCodeView.highlighter(
    Highlighter this.highlighter, {
    this.theme,
    this.controller,
    this.searchController,
    this.selectionController,
    this.showLineNumbers = true,
    this.dualLineNumbers = false,
    this.showDiffMarks = false,
    this.softWrap = false,
    this.selectable = true,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.overlaysForLine,
    this.lineDecorationOf,
    this.onLineTap,
    this.checkpointsPerFrame = 8,
    super.key,
  }) : code = null,
       utf8Bytes = null,
       highlighted = null,
       streamController = null,
       language = null,
       path = null,
       fence = null,
       registry = null;

  /// Creates a viewer bound to a live [GlazeStreamController].
  const GlazeCodeView.stream(
    GlazeStreamController this.streamController, {
    this.theme,
    this.controller,
    this.searchController,
    this.selectionController,
    this.showLineNumbers = true,
    this.dualLineNumbers = false,
    this.showDiffMarks = false,
    this.softWrap = false,
    this.selectable = true,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.overlaysForLine,
    this.lineDecorationOf,
    this.onLineTap,
    this.checkpointsPerFrame = 8,
    super.key,
  }) : code = null,
       utf8Bytes = null,
       highlighted = null,
       highlighter = null,
       language = null,
       path = null,
       fence = null,
       registry = null;

  /// Creates a viewer backed by UTF-8 [utf8Bytes] without copying ASCII text.
  const GlazeCodeView.utf8(
    Uint8List this.utf8Bytes, {
    this.language,
    this.path,
    this.fence,
    this.registry,
    this.theme,
    this.controller,
    this.searchController,
    this.selectionController,
    this.showLineNumbers = true,
    this.dualLineNumbers = false,
    this.showDiffMarks = false,
    this.softWrap = false,
    this.selectable = true,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.overlaysForLine,
    this.lineDecorationOf,
    this.onLineTap,
    this.checkpointsPerFrame = 8,
    super.key,
  }) : code = null,
       highlighted = null,
       highlighter = null,
       streamController = null;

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

  /// Whether to reserve two line-number columns in the gutter (for diffs).
  final bool dualLineNumbers;

  /// Whether to reserve space for `+`/`−` diff markers in the gutter.
  final bool showDiffMarks;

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

  /// Optional per-line decoration builder for diff fills, dual numbers, and
  /// gutter marks.
  final GlazeLineDecorationBuilder? lineDecorationOf;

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
  final _metrics = GlazeTextMetricsCache();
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
        utf8Bytes: bytes,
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
      source: code,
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
        _viewController.scrollToMatch(match, charAdvance: advance);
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
        final len = snap.lineLength(i);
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

  Widget _buildSliver(
    GlazeThemeData theme,
    GlazeCodeViewController viewController,
    GlazeSelectionController selectionController,
  ) {
    final sel = widget.selectable ? selectionController : null;
    final shift = widget.softWrap ? null : viewController.horizontalOffset;
    if (widget.highlighted case final snap?) {
      return SliverGlazeCode.highlighted(
        snap,
        theme: theme,
        showLineNumbers: widget.showLineNumbers,
        dualLineNumbers: widget.dualLineNumbers,
        showDiffMarks: widget.showDiffMarks,
        softWrap: widget.softWrap,
        bridgeSpaces: widget.bridgeSpaces,
        rainbowBrackets: widget.rainbowBrackets,
        activeLine: widget.activeLine,
        searchController: widget.searchController,
        selectionController: sel,
        horizontalOffset: shift,
        overlaysForLine: widget.overlaysForLine,
        lineDecorationOf: widget.lineDecorationOf,
        onLineTap: widget.onLineTap,
        checkpointsPerFrame: widget.checkpointsPerFrame,
        metricsController: viewController,
      );
    }
    if (widget.streamController case final stream?) {
      return SliverGlazeCode.stream(
        stream,
        theme: theme,
        showLineNumbers: widget.showLineNumbers,
        dualLineNumbers: widget.dualLineNumbers,
        showDiffMarks: widget.showDiffMarks,
        softWrap: widget.softWrap,
        bridgeSpaces: widget.bridgeSpaces,
        rainbowBrackets: widget.rainbowBrackets,
        activeLine: widget.activeLine,
        searchController: widget.searchController,
        selectionController: sel,
        horizontalOffset: shift,
        overlaysForLine: widget.overlaysForLine,
        lineDecorationOf: widget.lineDecorationOf,
        onLineTap: widget.onLineTap,
        checkpointsPerFrame: widget.checkpointsPerFrame,
        metricsController: viewController,
      );
    }
    return SliverGlazeCode.highlighter(
      _effectiveHighlighter!,
      theme: theme,
      showLineNumbers: widget.showLineNumbers,
      dualLineNumbers: widget.dualLineNumbers,
      showDiffMarks: widget.showDiffMarks,
      softWrap: widget.softWrap,
      bridgeSpaces: widget.bridgeSpaces,
      rainbowBrackets: widget.rainbowBrackets,
      activeLine: widget.activeLine,
      searchController: widget.searchController,
      selectionController: sel,
      horizontalOffset: shift,
      overlaysForLine: widget.overlaysForLine,
      lineDecorationOf: widget.lineDecorationOf,
      onLineTap: widget.onLineTap,
      checkpointsPerFrame: widget.checkpointsPerFrame,
      metricsController: viewController,
    );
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
    viewController.attachMetrics(lineHeight, lineCount);

    final gutter = theme.gutter;
    final gutterWidth = !widget.showLineNumbers
        ? 0.0
        : ((_glyphs = GlazeGutterGlyphs.reuseOrCreate(
                    _glyphs,
                    gutter,
                    scaler,
                  )).widthForDigits(
                    lineCount,
                    minWidth: gutter.minWidth,
                    horizontalPadding: gutter.horizontalPadding,
                  ) *
                  (widget.dualLineNumbers ? 2 : 1)) +
              (widget.showDiffMarks ? gutter.markWidth : 0);

    Widget scrollView = CustomScrollView(
      controller: viewController.verticalController,
      slivers: [_buildSliver(theme, viewController, selectionController)],
    );

    if (widget.selectable) {
      final selectable = GlazeVirtualSelectable(
        controller: selectionController,
        verticalController: viewController.verticalController,
        horizontalController: widget.softWrap
            ? null
            : viewController.horizontalController,
        codeLeft: gutterWidth,
        child: scrollView,
      );
      final hasMaterialLocalizations =
          Localizations.maybeLocaleOf(context) != null &&
          Localizations.of<MaterialLocalizations>(
                context,
                MaterialLocalizations,
              ) !=
              null;
      final hasOverlay = Overlay.maybeOf(context) != null;
      if (hasMaterialLocalizations) {
        scrollView = SelectionArea(child: selectable);
      } else if (hasOverlay) {
        scrollView = SelectableRegion(
          selectionControls: emptyTextSelectionControls,
          child: selectable,
        );
      }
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
              child: RawScrollbar(
                controller: viewController.horizontalController,
                thumbVisibility: false,
                thickness: 6,
                radius: const Radius.circular(3),
                thumbColor: gutter.dividerColor,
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
