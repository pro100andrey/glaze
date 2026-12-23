/// Framed syntax-highlighted code block widget for Markdown fences, cards,
/// and incremental streaming responses.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../controller/glaze_stream_controller.dart';
import '../internal/block_selection.dart';
import '../internal/min_width.dart';
import '../internal/text_metrics_cache.dart';
import '../rendering/glaze_gutter.dart';
import '../span/language_spec.dart';
import '../span/span_builder.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';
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
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this.onLineTap,
    this.onTokenTap,
    this.tabSize = 0,
    super.key,
  }) : assert(maxLines == null || maxLines >= 0, 'maxLines must be >= 0');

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
  final _horizontal = ScrollController();
  final _metrics = GlazeTextMetricsCache();
  GlazeSpanBuilder? _builder;
  GlazeGutterGlyphs? _glyphs;
  Timer? _copiedTimer;
  var _copied = false;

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
    widget.streamController?.addListener(_onStreamUpdate);
    widget.streamController?.document.addEditListener(_handleStreamEdit);
  }

  @override
  void didUpdateWidget(GlazeCodeBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.streamController, widget.streamController)) {
      oldWidget.streamController?.removeListener(_onStreamUpdate);
      oldWidget.streamController?.document.removeEditListener(
        _handleStreamEdit,
      );
      _resetStreamCache();
      widget.streamController?.addListener(_onStreamUpdate);
      widget.streamController?.document.addEditListener(_handleStreamEdit);
    }
  }

  void _handleStreamEdit(LineEdit edit) {
    if (edit.start < _streamDirtyFrom) {
      _streamDirtyFrom = edit.start;
    }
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
    _copiedTimer?.cancel();
    widget.streamController?.removeListener(_onStreamUpdate);
    widget.streamController?.document.removeEditListener(_handleStreamEdit);
    _horizontal.dispose();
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
    var builder = _builder;
    if (builder == null || builder.tabSize != widget.tabSize) {
      builder = _builder = GlazeSpanBuilder(theme, tabSize: widget.tabSize);
    }
    builder.updateTheme(theme);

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
    final lineHeight = _metrics.resolve(style, scaler).lineHeight;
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
              onLineIndexTap: widget.onLineTap == null ? null : _handleLineTap,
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
    final body = Directionality(
      textDirection: TextDirection.ltr,
      child: MinWidthClip(
        minWidth: gutterWidth + block.padding.horizontal,
        child: rows,
      ),
    );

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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?header,
            body,
          ],
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: block.backgroundColor,
        borderRadius: block.borderRadius,
      ),
      child: card,
    );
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
