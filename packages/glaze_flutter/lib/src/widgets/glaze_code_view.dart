/// Virtualized code viewer widget built for 100,000+ line files using only
/// `package:flutter/widgets.dart` (`RawScrollbar`, zero `material_ui` import).
library;

import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/diff.dart';
import 'package:glaze/glaze.dart';
import 'package:material_ui/material_ui.dart'
    show MaterialLocalizations, SelectionArea;

import '../controller/glaze_search_controller.dart';
import '../controller/glaze_stream_controller.dart';
import '../internal/code_extent.dart';
import '../internal/text_metrics_cache.dart';
import '../rendering/glaze_gutter.dart';
import '../selection/glaze_selection_controller.dart';
import '../selection/glaze_virtual_selectable.dart';
import '../span/language_spec.dart';
import '../span/line_overlay.dart';
import '../span/span_builder.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';
import 'glaze_code_view_controller.dart';
import 'glaze_line_decoration.dart';
import 'glaze_token.dart';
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
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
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

  /// Creates a viewer displaying a parsed [UnifiedDiff] with target-language
  /// syntax highlighting, dual line numbers, `+`/`−` marks, and intraline
  /// overlays.
  ///
  /// When [theme] is omitted, diff row and intraline colors are derived from
  /// the ambient `GlazeTheme.of(context)`.
  GlazeCodeView.diff(
    UnifiedDiff diff, {
    this.theme,
    this.controller,
    this.searchController,
    this.selectionController,
    this.showLineNumbers = true,
    this.dualLineNumbers = true,
    this.showDiffMarks = true,
    this.softWrap = false,
    this.selectable = true,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.activeLine,
    this.overlaysForLine,
    this.onLineTap,
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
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
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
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
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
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
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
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
    this.onTokenTap,
    this.checkpointsPerFrame = 8,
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

  /// Columns from one tab stop to the next; 0 or less, the default, hands tabs
  /// to the paragraph as they are.
  ///
  /// Every column taken or given by the view stays one of the source text: a
  /// selection, search matches, overlays and tapped tokens. A copied line has
  /// its tabs.
  final int tabSize;

  /// Whether a line has text to copy; without it every line has.
  ///
  /// Neither a row without text, such as the head of a part of a diff, nor its
  /// line break is selected or copied. It is drawn as any other row. The view
  /// gives it to its [selectionController] with the rest of the source.
  final bool Function(int line)? hasTextOf;

  /// Optional callback invoked when a gutter line number is tapped (0-based).
  final ValueChanged<int>? onLineTap;

  /// Optional callback invoked when a token of the code is tapped.
  ///
  /// A drag, a long press, and a tap beside the text do not call it. Each tap
  /// of a double tap does. A tap detector around the view gets the tap too.
  final ValueChanged<GlazeToken>? onTokenTap;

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
  var _lastReveal = 0;

  final _extent = CodeExtent();
  Object? _extentSource;
  var _extentLineCount = 0;
  var _extentVersion = 0;

  // Document whose edits [_handleEdit] hears of.
  EditableSourceDocument? _followed;
  Drag? _pan;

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
    _lastReveal = widget.searchController?.revealGeneration ?? 0;
    _handleSearchChanged();
  }

  /// Follows the edits of [document] to keep [_extent] current.
  void _follow(EditableSourceDocument? document) {
    if (identical(document, _followed)) {
      return;
    }
    _followed?.removeEditListener(_handleEdit);
    _followed = document;
    document?.addEditListener(_handleEdit);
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
      _lastMatch = null;
      _lastReveal = widget.searchController?.revealGeneration ?? 0;
      _handleSearchChanged();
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
    if (sourceChanged) {
      _rebuildOwnedHighlighter();
      _follow(null);
      _extentSource = null;
    } else if (oldWidget.tabSize != widget.tabSize) {
      _extentSource = null;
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
    final reveal = widget.searchController?.revealGeneration ?? 0;
    final wanted = match != _lastMatch || reveal != _lastReveal;
    _lastMatch = match;
    _lastReveal = reveal;
    if (match == null || !wanted) {
      return;
    }
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final theme = widget.theme ?? GlazeTheme.of(context);
        final scaler = MediaQuery.textScalerOf(context);
        final style = renderedCodeStyle(context, theme.textStyle);
        var advance = _metrics.resolve(style, scaler).charAdvance;
        // Columns are not all one advance wide, so measure up to the match.
        if (!widget.softWrap &&
            match.start > 0 &&
            match.line < _resolveLineCount()) {
          final text = _lineText(match.line);
          if (match.start <= text.length) {
            final before = GlazeTabStops(
              widget.tabSize,
            ).drawnText(text.substring(0, match.start));
            advance = measureCodeWidth(before, style, scaler) / match.start;
          }
        }
        _viewController.scrollToMatch(match, charAdvance: advance);
      })
      ..ensureVisualUpdate();
  }

  String _lineText(int line) =>
      widget.highlighted?.lineText(line) ?? _effectiveHighlighter!.line(line);

  @override
  void dispose() {
    _pan?.cancel();
    _pan = null;
    _follow(null);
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

  /// Brings the widest-line tracker up to date; the edits of a document keep it
  /// current without looking at the lines they did not touch.
  void _measureExtent(int lineCount) {
    final snap = widget.highlighted;
    final highlighter = snap == null ? _effectiveHighlighter : null;
    final lines = highlighter?.source;
    final document = lines is EditableSourceDocument ? lines : null;
    _follow(document);
    final source = snap ?? document ?? highlighter;
    // The edits of a document are followed one by one; without one they are
    // only counted.
    final version = document == null ? highlighter?.version ?? 0 : 0;
    if (identical(source, _extentSource) &&
        lineCount == _extentLineCount &&
        version == _extentVersion) {
      return;
    }
    _extentSource = source;
    _extentLineCount = lineCount;
    _extentVersion = version;
    _extent.tabSize = widget.tabSize;
    _extent.rescan(
      lineCount,
      lengthOf: snap?.lineLength ?? highlighter!.lineLength,
      isAscii: snap?.isAsciiLine ?? highlighter!.isAsciiLine,
      textOf: _lineText,
    );
  }

  void _handleEdit(LineEdit edit) {
    final document = _followed!;
    if (!identical(document, _extentSource)) {
      return;
    }
    _extentLineCount = document.lineCount;
    final kept = _extent.replace(
      edit.start,
      edit.end,
      edit.inserted,
      lengthOf: document.lineLength,
      isAscii: document.isAsciiLine,
      textOf: document.readLine,
    );
    if (!kept) {
      _extentSource = null;
    }
  }

  void _startPan(DragStartDetails details) {
    final hc = _viewController.horizontalController;
    if (hc.positions.isNotEmpty) {
      _pan = hc.positions.last.drag(details, () => _pan = null);
    }
  }

  Widget _buildSliver(
    GlazeThemeData theme,
    GlazeCodeViewController viewController,
    GlazeSelectionController selectionController,
  ) {
    final sel = widget.selectable ? selectionController : null;
    final shift = widget.softWrap ? null : viewController.horizontalOffset;
    if (widget._diff case final diff?) {
      return SliverGlazeCode.diff(
        diff,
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
        onLineTap: widget.onLineTap,
        onTokenTap: widget.onTokenTap,
        checkpointsPerFrame: widget.checkpointsPerFrame,
        metricsController: viewController,
        tabSize: widget.tabSize,
        hasTextOf: widget.hasTextOf,
      );
    }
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
        onTokenTap: widget.onTokenTap,
        checkpointsPerFrame: widget.checkpointsPerFrame,
        metricsController: viewController,
        tabSize: widget.tabSize,
        hasTextOf: widget.hasTextOf,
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
        onTokenTap: widget.onTokenTap,
        checkpointsPerFrame: widget.checkpointsPerFrame,
        metricsController: viewController,
        tabSize: widget.tabSize,
        hasTextOf: widget.hasTextOf,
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
      onTokenTap: widget.onTokenTap,
      checkpointsPerFrame: widget.checkpointsPerFrame,
      metricsController: viewController,
      tabSize: widget.tabSize,
      hasTextOf: widget.hasTextOf,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme ?? GlazeTheme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final viewController = _viewController;
    final selectionController = _selectionController;
    final style = renderedCodeStyle(context, theme.textStyle);
    final metrics = _metrics.resolve(style, scaler);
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
      _measureExtent(lineCount);
      final contentWidth =
          _extent.width(
            charAdvance: metrics.charAdvance,
            style: style,
            scaler: scaler,
            textOf: _lineText,
          ) +
          24;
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
            Expanded(
              child: Stack(
                fit: StackFit.passthrough,
                children: [
                  scrollView,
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
                controller: viewController.horizontalController,
                thumbVisibility: false,
                thickness: 6,
                radius: const Radius.circular(3),
                thumbColor: gutter.dividerColor,
                // Shrinking content moves the position without notifying.
                child: NotificationListener<ScrollMetricsNotification>(
                  onNotification: (_) {
                    viewController.syncHorizontalOffset();
                    return false;
                  },
                  child: SingleChildScrollView(
                    controller: viewController.horizontalController,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(width: contentWidth, height: 10),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Code is left to right whatever the ambient direction is.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(color: theme.backgroundColor, child: scrollView),
    );
  }
}
