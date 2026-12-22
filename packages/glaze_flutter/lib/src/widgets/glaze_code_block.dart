/// Framed syntax-highlighted code block widget for Markdown fences, cards,
/// and streaming responses.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../controller/glaze_stream_controller.dart';
import '../span/language_spec.dart';
import '../span/span_builder.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';
import 'glaze_gutter.dart';

/// Framed code card with isolated horizontal scrolling, optional pinned line
/// numbers, and an optional header with a dependency-free Copy action.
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

  @override
  State<GlazeCodeBlock> createState() => _GlazeCodeBlockState();
}

class _GlazeCodeBlockState extends State<GlazeCodeBlock> {
  final _horizontal = ScrollController();
  GlazeSpanBuilder? _builder;
  GlazeGutterGlyphs? _glyphs;
  Timer? _copiedTimer;
  var _copied = false;

  String? _cachedCode;
  Language? _cachedLanguage;
  Highlighted? _cachedSnapshot;
  TextStyle? _cachedMeasureStyle;
  TextScaler? _cachedMeasureScaler;
  double _cachedLineHeight = 0;

  @override
  void initState() {
    super.initState();
    widget.streamController?.addListener(_onStreamUpdate);
  }

  @override
  void didUpdateWidget(GlazeCodeBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.streamController, widget.streamController)) {
      oldWidget.streamController?.removeListener(_onStreamUpdate);
      widget.streamController?.addListener(_onStreamUpdate);
    }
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
    _horizontal.dispose();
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

  static String? _firstLineOf(String text) {
    if (text.isEmpty) {
      return null;
    }
    final nl = text.indexOf('\n');
    return nl < 0 ? text : text.substring(0, nl);
  }

  double _measureLineHeight(TextStyle style, TextScaler scaler) {
    if (_cachedMeasureStyle == style && _cachedMeasureScaler == scaler) {
      return _cachedLineHeight;
    }
    final painter = TextPainter(
      text: TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final height = painter.height;
    painter.dispose();
    _cachedMeasureStyle = style;
    _cachedMeasureScaler = scaler;
    return _cachedLineHeight = height;
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme ?? GlazeTheme.of(context);
    final block = theme.block;
    final scaler = MediaQuery.textScalerOf(context);
    final builder = (_builder ??= GlazeSpanBuilder(theme))..updateTheme(theme);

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
        firstLine: _firstLineOf(widget.code),
        registry: widget.registry,
      );
      if (_cachedCode != widget.code || !identical(_cachedLanguage, language)) {
        _cachedCode = widget.code;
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

    final lineHeight = _measureLineHeight(theme.textStyle, scaler);
    final gutter = theme.gutter;
    final glyphs = widget.showLineNumbers ? _glyphsFor(theme, scaler) : null;
    final gutterWidth = glyphs == null
        ? 0.0
        : glyphs.widthForDigits(
            totalLines,
            minWidth: gutter.minWidth,
            horizontalPadding: gutter.horizontalPadding,
          );

    final codeRows = <Widget>[];
    final gutterRows = <Widget>[];
    var depth = 0;
    for (var i = 0; i < displayLines; i++) {
      final built = liveHighlighter != null
          ? builder.buildHighlighterLineWithBrackets(
              liveHighlighter,
              i,
              lineText: liveHighlighter.line(i),
              baseStyle: theme.textStyle,
              bridgeSpaces: widget.bridgeSpaces,
              rainbowBrackets: widget.rainbowBrackets,
              initialBracketDepth: depth,
            )
          : builder.buildHighlightedLineWithBrackets(
              staticSnap!,
              i,
              lineText: staticSnap.lineText(i),
              baseStyle: theme.textStyle,
              bridgeSpaces: widget.bridgeSpaces,
              rainbowBrackets: widget.rainbowBrackets,
              initialBracketDepth: depth,
            );
      depth = built.endBracketDepth;
      codeRows.add(
        SizedBox(
          height: lineHeight,
          child: Text.rich(
            built.span,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
          ),
        ),
      );
      if (glyphs != null) {
        final onTap = widget.onLineTap;
        gutterRows.add(
          GlazeGutter(
            glyphs: glyphs,
            width: gutterWidth,
            height: lineHeight,
            lineNumber: i + 1,
            backgroundColor: gutter.backgroundColor,
            dividerColor: gutter.dividerColor,
            horizontalPadding: gutter.horizontalPadding,
            onLineTap: onTap == null ? null : () => onTap(i),
          ),
        );
      }
    }

    final body = Row(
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
              children: gutterRows,
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            controller: _horizontal,
            scrollDirection: Axis.horizontal,
            padding: block.padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: codeRows,
            ),
          ),
        ),
      ],
    );

    final label = widget.headerLabel ?? language.name;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: block.backgroundColor,
        border: Border.all(color: block.borderColor),
        borderRadius: block.borderRadius,
      ),
      child: ClipRRect(
        borderRadius: block.borderRadius,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.showHeader)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: block.headerBackgroundColor,
                  border: Border(bottom: BorderSide(color: block.borderColor)),
                ),
                child: Padding(
                  padding: block.headerPadding,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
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
                          onTap: () => unawaited(
                            _copy(stream?.text ?? widget.code),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            body,
          ],
        ),
      ),
    );
  }
}

final class _CopyButton extends StatelessWidget {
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
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: copied ? 'Copied' : 'Copy code',
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomPaint(
              size: const Size.square(14),
              painter: copied
                  ? _CheckIconPainter(color)
                  : _CopyIconPainter(color),
            ),
            if (copied) ...[
              const SizedBox(width: 4),
              Text('Copied', style: textStyle),
            ],
          ],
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
