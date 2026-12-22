/// Zero-closure `TextSpan` builder with run coalescing, ASCII space bridging,
/// rainbow bracket coloring, horizontal clipping, and priority overlay merging.
library;

import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../theme/bracket_palette.dart';
import '../theme/glaze_theme_data.dart';
import '../theme/token_styles.dart';
import 'line_overlay.dart';

/// Builds [TextSpan] trees from `glaze` token streams with minimal allocations.
///
/// Style lookup uses a cached [TokenTable] derived from
/// [GlazeThemeData.tokens]. Token visiting uses a static [LineRunVisitor]
/// tear-off and reusable scratch lists so per-line rendering allocates zero
/// closures.
final class GlazeSpanBuilder {
  /// Creates a span builder configured for [theme].
  GlazeSpanBuilder(this.theme)
    : _cachedTokens = theme.tokens,
      _table = theme.tokens.toTable();

  /// Active theme configuration.
  GlazeThemeData theme;

  GlazeTokenStyles _cachedTokens;
  TokenTable<TextStyle?> _table;
  GlazeBracketPalette? _cachedPalette;
  TextStyle? _cachedPlainBase;
  TextStyle? _cachedPunctBase;
  var _hasBracketCache = false;
  List<TextStyle> _plainBracketStyles = const [];
  List<TextStyle> _punctBracketStyles = const [];
  var _plainUnmatchedStyle = const TextStyle();
  var _punctUnmatchedStyle = const TextStyle();
  final _collector = _RunCollector();
  final _segStarts = <int>[];
  final _segEnds = <int>[];
  final _segStyles = <TextStyle?>[];
  final _segKinds = <int>[];
  final _bounds = <int>[];
  final _activeOverlays = <GlazeLineOverlay>[];
  final _outStarts = <int>[];
  final _outEnds = <int>[];
  final _outStyles = <TextStyle?>[];

  /// Updates [theme] and refreshes the cached [TokenTable] only when token
  /// styles changed.
  void updateTheme(GlazeThemeData next) {
    theme = next;
    if (!identical(next.tokens, _cachedTokens) &&
        next.tokens != _cachedTokens) {
      _cachedTokens = next.tokens;
      _table = next.tokens.toTable();
    }
  }

  TokenTable<TextStyle?> _tableFor(GlazeThemeData current) {
    if (!identical(current.tokens, _cachedTokens)) {
      if (current.tokens != _cachedTokens) {
        _cachedTokens = current.tokens;
        _table = current.tokens.toTable();
      } else {
        _cachedTokens = current.tokens;
      }
    }
    return _table;
  }

  /// Builds a [TextSpan] for [text] and its packed [tokens].
  TextSpan buildLine(
    String text,
    LineTokens tokens, {
    TextStyle? baseStyle,
    int startCol = 0,
    int? endCol,
    List<GlazeLineOverlay>? overlays,
    bool bridgeSpaces = true,
    bool? rainbowBrackets,
    int initialBracketDepth = 0,
    bool allowUnmatchedBrackets = true,
  }) => buildLineWithBrackets(
    text,
    tokens,
    baseStyle: baseStyle,
    startCol: startCol,
    endCol: endCol,
    overlays: overlays,
    bridgeSpaces: bridgeSpaces,
    rainbowBrackets: rainbowBrackets,
    initialBracketDepth: initialBracketDepth,
    allowUnmatchedBrackets: allowUnmatchedBrackets,
  ).span;

  /// Builds a [TextSpan] for [text] and [tokens] while returning the updated
  /// rainbow bracket nesting depth after the line.
  ({TextSpan span, int endBracketDepth}) buildLineWithBrackets(
    String text,
    LineTokens tokens, {
    TextStyle? baseStyle,
    int startCol = 0,
    int? endCol,
    List<GlazeLineOverlay>? overlays,
    bool bridgeSpaces = true,
    bool? rainbowBrackets,
    int initialBracketDepth = 0,
    bool allowUnmatchedBrackets = true,
  }) {
    final (from, limit) = _clipColumns(text, startCol, endCol);
    final effectiveBase = baseStyle ?? theme.textStyle;
    if (limit <= from) {
      return (
        span: TextSpan(text: '', style: effectiveBase),
        endBracketDepth: initialBracketDepth,
      );
    }
    _collector.reset();
    tokens.visitRuns(
      text.length,
      _collector,
      _collectRun,
      startCol: from,
      endCol: limit,
    );
    return _assemble(
      text,
      from,
      limit,
      effectiveBase,
      overlays: overlays,
      bridgeSpaces: bridgeSpaces,
      rainbowBrackets: rainbowBrackets,
      initialBracketDepth: initialBracketDepth,
      allowUnmatchedBrackets: allowUnmatchedBrackets,
    );
  }

  /// Builds a [TextSpan] for [line] in [highlighter] without allocating a
  /// `LineTokens` wrapper.
  TextSpan buildHighlighterLine(
    Highlighter highlighter,
    int line, {
    String? lineText,
    TextStyle? baseStyle,
    int startCol = 0,
    int? endCol,
    List<GlazeLineOverlay>? overlays,
    bool bridgeSpaces = true,
    bool? rainbowBrackets,
    int initialBracketDepth = 0,
    bool allowUnmatchedBrackets = true,
  }) => buildHighlighterLineWithBrackets(
    highlighter,
    line,
    lineText: lineText,
    baseStyle: baseStyle,
    startCol: startCol,
    endCol: endCol,
    overlays: overlays,
    bridgeSpaces: bridgeSpaces,
    rainbowBrackets: rainbowBrackets,
    initialBracketDepth: initialBracketDepth,
    allowUnmatchedBrackets: allowUnmatchedBrackets,
  ).span;

  /// Builds a [TextSpan] for [line] in [highlighter] while returning the
  /// updated rainbow bracket nesting depth after the line.
  ({TextSpan span, int endBracketDepth}) buildHighlighterLineWithBrackets(
    Highlighter highlighter,
    int line, {
    String? lineText,
    TextStyle? baseStyle,
    int startCol = 0,
    int? endCol,
    List<GlazeLineOverlay>? overlays,
    bool bridgeSpaces = true,
    bool? rainbowBrackets,
    int initialBracketDepth = 0,
    bool allowUnmatchedBrackets = true,
  }) {
    final text = lineText ?? highlighter.line(line);
    final (from, limit) = _clipColumns(text, startCol, endCol);
    final effectiveBase = baseStyle ?? theme.textStyle;
    if (limit <= from) {
      return (
        span: TextSpan(text: '', style: effectiveBase),
        endBracketDepth: initialBracketDepth,
      );
    }
    _collector.reset();
    highlighter.visitLineRuns(
      line,
      _collector,
      _collectRun,
      startCol: from,
      endCol: limit,
    );
    return _assemble(
      text,
      from,
      limit,
      effectiveBase,
      overlays: overlays,
      bridgeSpaces: bridgeSpaces,
      rainbowBrackets: rainbowBrackets,
      initialBracketDepth: initialBracketDepth,
      allowUnmatchedBrackets: allowUnmatchedBrackets,
    );
  }

  /// Builds a [TextSpan] for [line] in [highlighted] without allocating a
  /// `LineTokens` wrapper.
  TextSpan buildHighlightedLine(
    Highlighted highlighted,
    int line, {
    String? lineText,
    TextStyle? baseStyle,
    int startCol = 0,
    int? endCol,
    List<GlazeLineOverlay>? overlays,
    bool bridgeSpaces = true,
    bool? rainbowBrackets,
    int initialBracketDepth = 0,
    bool allowUnmatchedBrackets = true,
  }) => buildHighlightedLineWithBrackets(
    highlighted,
    line,
    lineText: lineText,
    baseStyle: baseStyle,
    startCol: startCol,
    endCol: endCol,
    overlays: overlays,
    bridgeSpaces: bridgeSpaces,
    rainbowBrackets: rainbowBrackets,
    initialBracketDepth: initialBracketDepth,
    allowUnmatchedBrackets: allowUnmatchedBrackets,
  ).span;

  /// Builds a [TextSpan] for [line] in [highlighted] while returning the
  /// updated rainbow bracket nesting depth after the line.
  ({TextSpan span, int endBracketDepth}) buildHighlightedLineWithBrackets(
    Highlighted highlighted,
    int line, {
    String? lineText,
    TextStyle? baseStyle,
    int startCol = 0,
    int? endCol,
    List<GlazeLineOverlay>? overlays,
    bool bridgeSpaces = true,
    bool? rainbowBrackets,
    int initialBracketDepth = 0,
    bool allowUnmatchedBrackets = true,
  }) {
    final text = lineText ?? highlighted.lineText(line);
    final (from, limit) = _clipColumns(text, startCol, endCol);
    final effectiveBase = baseStyle ?? theme.textStyle;
    if (limit <= from) {
      return (
        span: TextSpan(text: '', style: effectiveBase),
        endBracketDepth: initialBracketDepth,
      );
    }
    _collector.reset();
    highlighted.visitLineRuns(
      line,
      _collector,
      _collectRun,
      startCol: from,
      endCol: limit,
    );
    return _assemble(
      text,
      from,
      limit,
      effectiveBase,
      overlays: overlays,
      bridgeSpaces: bridgeSpaces,
      rainbowBrackets: rainbowBrackets,
      initialBracketDepth: initialBracketDepth,
      allowUnmatchedBrackets: allowUnmatchedBrackets,
    );
  }

  /// Advances rainbow bracket nesting depth across [line] in [highlighted]
  /// without constructing any [TextSpan] objects (or allocating a line [String]
  /// when [lineText] is omitted).
  int advanceHighlightedBracketDepth(
    Highlighted highlighted,
    int line,
    int initialDepth, {
    String? lineText,
  }) {
    if (lineText != null) {
      if (lineText.isEmpty || !_containsBracket(lineText, 0, lineText.length)) {
        return initialDepth;
      }
      _collector.reset();
      highlighted.visitLineRuns(line, _collector, _collectRun);
      return _advanceCollectedBracketDepth(lineText, initialDepth);
    }
    final len = highlighted.lineLength(line);
    if (len == 0 || !_containsBracketHighlighted(highlighted, line, len)) {
      return initialDepth;
    }
    _collector.reset();
    highlighted.visitLineRuns(line, _collector, _collectRun);
    return _advanceCollectedBracketDepthHighlighted(
      highlighted,
      line,
      len,
      initialDepth,
    );
  }

  /// Advances rainbow bracket nesting depth across [line] in [highlighter]
  /// without constructing any [TextSpan] objects (or allocating a line [String]
  /// when [lineText] is omitted).
  int advanceHighlighterBracketDepth(
    Highlighter highlighter,
    int line,
    int initialDepth, {
    String? lineText,
  }) {
    if (lineText != null) {
      if (lineText.isEmpty || !_containsBracket(lineText, 0, lineText.length)) {
        return initialDepth;
      }
      _collector.reset();
      highlighter.visitLineRuns(line, _collector, _collectRun);
      return _advanceCollectedBracketDepth(lineText, initialDepth);
    }
    final len = highlighter.lineLength(line);
    if (len == 0 || !_containsBracketHighlighter(highlighter, line, len)) {
      return initialDepth;
    }
    _collector.reset();
    highlighter.visitLineRuns(line, _collector, _collectRun);
    return _advanceCollectedBracketDepthHighlighter(
      highlighter,
      line,
      len,
      initialDepth,
    );
  }

  int _advanceCollectedBracketDepthHighlighted(
    Highlighted highlighted,
    int line,
    int len,
    int initialDepth,
  ) {
    final runCount = _collector.count;
    var cursor = 0;
    var depth = initialDepth;
    for (var i = 0; i < runCount; i++) {
      final s = _collector.starts[i];
      final e = _collector.ends[i];
      final kindIndex = _collector.kinds[i];
      if (s > cursor) {
        depth = _scanBracketDepthHighlighted(
          highlighted,
          line,
          cursor,
          s,
          depth,
        );
      }
      if (kindIndex == TokenKind.plain.index ||
          kindIndex == TokenKind.punctuation.index) {
        depth = _scanBracketDepthHighlighted(highlighted, line, s, e, depth);
      }
      cursor = e;
    }
    if (cursor < len) {
      depth = _scanBracketDepthHighlighted(
        highlighted,
        line,
        cursor,
        len,
        depth,
      );
    }
    return depth;
  }

  int _advanceCollectedBracketDepthHighlighter(
    Highlighter highlighter,
    int line,
    int len,
    int initialDepth,
  ) {
    final runCount = _collector.count;
    var cursor = 0;
    var depth = initialDepth;
    for (var i = 0; i < runCount; i++) {
      final s = _collector.starts[i];
      final e = _collector.ends[i];
      final kindIndex = _collector.kinds[i];
      if (s > cursor) {
        depth = _scanBracketDepthHighlighter(
          highlighter,
          line,
          cursor,
          s,
          depth,
        );
      }
      if (kindIndex == TokenKind.plain.index ||
          kindIndex == TokenKind.punctuation.index) {
        depth = _scanBracketDepthHighlighter(highlighter, line, s, e, depth);
      }
      cursor = e;
    }
    if (cursor < len) {
      depth = _scanBracketDepthHighlighter(
        highlighter,
        line,
        cursor,
        len,
        depth,
      );
    }
    return depth;
  }

  int _advanceCollectedBracketDepth(String text, int initialDepth) {
    final len = text.length;
    final runCount = _collector.count;
    var cursor = 0;
    var depth = initialDepth;
    for (var i = 0; i < runCount; i++) {
      final s = _collector.starts[i];
      final e = _collector.ends[i];
      final kindIndex = _collector.kinds[i];
      if (s > cursor) {
        depth = _scanBracketDepthRange(text, cursor, s, depth);
      }
      if (kindIndex == TokenKind.plain.index ||
          kindIndex == TokenKind.punctuation.index) {
        depth = _scanBracketDepthRange(text, s, e, depth);
      }
      cursor = e;
    }
    if (cursor < len) {
      depth = _scanBracketDepthRange(text, cursor, len, depth);
    }
    return depth;
  }

  /// Builds a single [TextSpan] covering every line in [highlighted].
  TextSpan buildDocument(
    Highlighted highlighted, {
    TextStyle? baseStyle,
    bool bridgeSpaces = true,
    bool? rainbowBrackets,
    List<GlazeLineOverlay>? Function(int line)? overlaysForLine,
  }) {
    final effectiveBase = baseStyle ?? theme.textStyle;
    final lineCount = highlighted.lineCount;
    if (lineCount == 0) {
      return TextSpan(text: '', style: effectiveBase);
    }
    final children = <InlineSpan>[];
    var depth = 0;
    for (var i = 0; i < lineCount; i++) {
      final text = highlighted.lineText(i);
      _collector.reset();
      highlighted.visitLineRuns(i, _collector, _collectRun);
      final built = _assemble(
        text,
        0,
        text.length,
        null,
        overlays: overlaysForLine?.call(i),
        bridgeSpaces: bridgeSpaces,
        rainbowBrackets: rainbowBrackets,
        initialBracketDepth: depth,
      );
      depth = built.endBracketDepth;
      children.add(built.span);
      if (i + 1 < lineCount) {
        children.add(const TextSpan(text: '\n'));
      }
    }
    return TextSpan(style: effectiveBase, children: children);
  }

  /// Clamps a column range to [text], widening a non-empty range so it never
  /// cuts a surrogate pair.
  static (int, int) _clipColumns(String text, int startCol, int? endCol) {
    final len = text.length;
    var from = startCol < 0 ? 0 : (startCol > len ? len : startCol);
    var limit = endCol == null
        ? len
        : (endCol < from ? from : (endCol > len ? len : endCol));
    if (limit > from) {
      if (_splitsPair(text, from)) {
        from--;
      }
      if (_splitsPair(text, limit)) {
        limit++;
      }
    }
    return (from, limit);
  }

  static bool _splitsPair(String text, int index) =>
      index > 0 &&
      index < text.length &&
      (text.codeUnitAt(index) & 0xFC00) == 0xDC00 &&
      (text.codeUnitAt(index - 1) & 0xFC00) == 0xD800;

  static void _collectRun(
    _RunCollector state,
    int start,
    int end,
    TokenKind kind,
  ) {
    state.add(start, end, kind.index);
  }

  ({TextSpan span, int endBracketDepth}) _assemble(
    String text,
    int from,
    int limit,
    TextStyle? effectiveBase, {
    required List<GlazeLineOverlay>? overlays,
    required bool bridgeSpaces,
    required bool? rainbowBrackets,
    required int initialBracketDepth,
    bool allowUnmatchedBrackets = true,
  }) {
    final palette = (rainbowBrackets ?? theme.rainbowBrackets != null)
        ? theme.rainbowBrackets
        : null;
    final hasOverlays = overlays != null && overlays.isNotEmpty;
    final runCount = _collector.count;
    final table = _tableFor(theme);

    // Fast path: wholly plain line without overlays or bracket coloring.
    if (runCount == 0 && !hasOverlays) {
      if (palette == null || !_containsBracket(text, from, limit)) {
        final slice = from == 0 && limit == text.length
            ? text
            : text.substring(from, limit);
        return (
          span: TextSpan(text: slice, style: effectiveBase),
          endBracketDepth: initialBracketDepth,
        );
      }
    }

    _segStarts.clear();
    _segEnds.clear();
    _segStyles.clear();
    _segKinds.clear();

    var cursor = from;
    for (var i = 0; i < runCount; i++) {
      final s = _collector.starts[i];
      final e = _collector.ends[i];
      final kindIndex = _collector.kinds[i];
      if (s > cursor) {
        _pushSegment(cursor, s, table.byIndex(0), 0);
      }
      _pushSegment(s, e, table.byIndex(kindIndex), kindIndex);
      cursor = e;
    }
    if (cursor < limit) {
      _pushSegment(cursor, limit, table.byIndex(0), 0);
    }

    var depth = initialBracketDepth;
    if (palette != null) {
      depth = _applyRainbowBrackets(
        text,
        palette,
        table,
        depth,
        allowUnmatchedBrackets: allowUnmatchedBrackets,
      );
    }

    if (bridgeSpaces) {
      _coalesceAndBridge(text);
    } else {
      _coalesceAdjacent();
    }

    if (hasOverlays) {
      _applyOverlays(text, from, limit, overlays);
    }

    return (
      span: _materializeSpan(text, effectiveBase),
      endBracketDepth: depth,
    );
  }

  void _pushSegment(int start, int end, TextStyle? style, int kindIndex) {
    if (end <= start) {
      return;
    }
    _segStarts.add(start);
    _segEnds.add(end);
    _segStyles.add(style);
    _segKinds.add(kindIndex);
  }

  void _ensureBracketStyles(
    GlazeBracketPalette palette,
    TextStyle? plainBase,
    TextStyle? punctBase,
  ) {
    if (_hasBracketCache &&
        _cachedPalette == palette &&
        _cachedPlainBase == plainBase &&
        _cachedPunctBase == punctBase) {
      return;
    }
    _hasBracketCache = true;
    _cachedPalette = palette;
    _cachedPlainBase = plainBase;
    _cachedPunctBase = punctBase;
    final colors = palette.colors;
    final plainList = colors.isEmpty
        ? const <TextStyle>[]
        : List<TextStyle>.generate(
            colors.length,
            (i) => plainBase == null
                ? TextStyle(color: colors[i])
                : plainBase.copyWith(color: colors[i]),
            growable: false,
          );
    final plainUnmatched = plainBase == null
        ? TextStyle(color: palette.unmatchedColor)
        : plainBase.copyWith(color: palette.unmatchedColor);
    _plainBracketStyles = plainList;
    _plainUnmatchedStyle = plainUnmatched;
    if (plainBase == punctBase) {
      _punctBracketStyles = plainList;
      _punctUnmatchedStyle = plainUnmatched;
    } else {
      _punctBracketStyles = colors.isEmpty
          ? const <TextStyle>[]
          : List<TextStyle>.generate(
              colors.length,
              (i) => punctBase == null
                  ? TextStyle(color: colors[i])
                  : punctBase.copyWith(color: colors[i]),
              growable: false,
            );
      _punctUnmatchedStyle = punctBase == null
          ? TextStyle(color: palette.unmatchedColor)
          : punctBase.copyWith(color: palette.unmatchedColor);
    }
  }

  int _applyRainbowBrackets(
    String text,
    GlazeBracketPalette palette,
    TokenTable<TextStyle?> table,
    int initialDepth, {
    required bool allowUnmatchedBrackets,
  }) {
    _ensureBracketStyles(
      palette,
      table.byIndex(TokenKind.plain.index),
      table.byIndex(TokenKind.punctuation.index),
    );
    final colorCount = palette.colors.length;
    final segCount = _segStarts.length;
    _outStarts.clear();
    _outEnds.clear();
    _outStyles.clear();
    var depth = initialDepth;

    for (var i = 0; i < segCount; i++) {
      final start = _segStarts[i];
      final end = _segEnds[i];
      final style = _segStyles[i];
      final kindIndex = _segKinds[i];
      final isCodeBracketHost =
          kindIndex == TokenKind.plain.index ||
          kindIndex == TokenKind.punctuation.index;
      if (!isCodeBracketHost) {
        _outStarts.add(start);
        _outEnds.add(end);
        _outStyles.add(style);
        continue;
      }
      final isPunct = kindIndex == TokenKind.punctuation.index;
      final styles = isPunct ? _punctBracketStyles : _plainBracketStyles;
      final unmatched = isPunct ? _punctUnmatchedStyle : _plainUnmatchedStyle;
      var chunkStart = start;
      for (var p = start; p < end; p++) {
        final unit = text.codeUnitAt(p);
        final isOpen = unit == 0x28 || unit == 0x5B || unit == 0x7B;
        final isClose = unit == 0x29 || unit == 0x5D || unit == 0x7D;
        if (!isOpen && !isClose) {
          continue;
        }
        if (p > chunkStart) {
          _outStarts.add(chunkStart);
          _outEnds.add(p);
          _outStyles.add(style);
        }
        final TextStyle bracketStyle;
        if (isOpen) {
          bracketStyle = colorCount == 0
              ? unmatched
              : styles[depth % colorCount];
          depth++;
        } else {
          depth--;
          if (depth < 0) {
            bracketStyle = allowUnmatchedBrackets || colorCount == 0
                ? unmatched
                : styles[0];
            depth = 0;
          } else {
            bracketStyle = colorCount == 0
                ? unmatched
                : styles[depth % colorCount];
          }
        }
        _outStarts.add(p);
        _outEnds.add(p + 1);
        _outStyles.add(bracketStyle);
        chunkStart = p + 1;
      }
      if (chunkStart < end) {
        _outStarts.add(chunkStart);
        _outEnds.add(end);
        _outStyles.add(style);
      }
    }

    _segStarts
      ..clear()
      ..addAll(_outStarts);
    _segEnds
      ..clear()
      ..addAll(_outEnds);
    _segStyles
      ..clear()
      ..addAll(_outStyles);
    return depth;
  }

  void _coalesceAdjacent() {
    if (_segStarts.length <= 1) {
      return;
    }
    var write = 0;
    for (var read = 1; read < _segStarts.length; read++) {
      if (_segEnds[write] == _segStarts[read] &&
          _segStyles[write] == _segStyles[read]) {
        _segEnds[write] = _segEnds[read];
      } else {
        write++;
        _segStarts[write] = _segStarts[read];
        _segEnds[write] = _segEnds[read];
        _segStyles[write] = _segStyles[read];
      }
    }
    final nextLen = write + 1;
    _segStarts.length = nextLen;
    _segEnds.length = nextLen;
    _segStyles.length = nextLen;
  }

  void _coalesceAndBridge(String text) {
    _coalesceAdjacent();
    if (_segStarts.length < 3) {
      return;
    }
    var write = 0;
    var read = 1;
    while (read < _segStarts.length) {
      final leftStyle = _segStyles[write];
      if (read + 1 < _segStarts.length &&
          leftStyle != null &&
          _canBridgeStyle(leftStyle) &&
          _segStyles[read] == null &&
          _segStyles[read + 1] == leftStyle &&
          _isAsciiSpaces(text, _segStarts[read], _segEnds[read])) {
        _segEnds[write] = _segEnds[read + 1];
        read += 2;
        continue;
      }
      if (_segEnds[write] == _segStarts[read] &&
          _segStyles[write] == _segStyles[read]) {
        _segEnds[write] = _segEnds[read];
        read++;
        continue;
      }
      write++;
      _segStarts[write] = _segStarts[read];
      _segEnds[write] = _segEnds[read];
      _segStyles[write] = _segStyles[read];
      read++;
    }
    final nextLen = write + 1;
    _segStarts.length = nextLen;
    _segEnds.length = nextLen;
    _segStyles.length = nextLen;
  }

  void _applyOverlays(
    String text,
    int from,
    int limit,
    List<GlazeLineOverlay> overlays,
  ) {
    _activeOverlays.clear();
    _bounds
      ..clear()
      ..add(from)
      ..add(limit);

    for (var i = 0; i < overlays.length; i++) {
      final ov = overlays[i];
      var s = ov.start < from ? from : ov.start;
      var e = ov.end > limit ? limit : ov.end;
      if (e <= s) {
        continue;
      }
      if (_splitsPair(text, s)) {
        s--;
      }
      if (_splitsPair(text, e)) {
        e++;
      }
      _activeOverlays.add(
        s == ov.start && e == ov.end
            ? ov
            : GlazeLineOverlay(
                start: s,
                end: e,
                style: ov.style,
                priority: ov.priority,
              ),
      );
      _bounds
        ..add(s)
        ..add(e);
    }
    if (_activeOverlays.isEmpty) {
      return;
    }

    for (var i = 0; i < _segStarts.length; i++) {
      _bounds
        ..add(_segStarts[i])
        ..add(_segEnds[i]);
    }
    _bounds.sort();
    // Deduplicate sorted boundary offsets in-place.
    var unique = 1;
    for (var i = 1; i < _bounds.length; i++) {
      if (_bounds[i] != _bounds[unique - 1]) {
        _bounds[unique++] = _bounds[i];
      }
    }
    _bounds.length = unique;

    // Sort overlays stably in-place by ascending priority so higher layers
    // merge last.
    if (_activeOverlays.length > 1) {
      for (var i = 1; i < _activeOverlays.length; i++) {
        final current = _activeOverlays[i];
        var j = i - 1;
        while (j >= 0 && _activeOverlays[j].priority > current.priority) {
          _activeOverlays[j + 1] = _activeOverlays[j];
          j--;
        }
        _activeOverlays[j + 1] = current;
      }
    }

    _outStarts.clear();
    _outEnds.clear();
    _outStyles.clear();
    var segIdx = 0;
    final segCount = _segStarts.length;

    for (var b = 0; b + 1 < _bounds.length; b++) {
      final s = _bounds[b];
      final e = _bounds[b + 1];
      if (e <= s) {
        continue;
      }
      while (segIdx < segCount && _segEnds[segIdx] <= s) {
        segIdx++;
      }
      var style = segIdx < segCount && _segStarts[segIdx] <= s
          ? _segStyles[segIdx]
          : null;
      for (var o = 0; o < _activeOverlays.length; o++) {
        final ov = _activeOverlays[o];
        if (ov.start <= s && ov.end >= e) {
          style = style == null ? ov.style : style.merge(ov.style);
        }
      }
      _outStarts.add(s);
      _outEnds.add(e);
      _outStyles.add(style);
    }

    _segStarts
      ..clear()
      ..addAll(_outStarts);
    _segEnds
      ..clear()
      ..addAll(_outEnds);
    _segStyles
      ..clear()
      ..addAll(_outStyles);
    _coalesceAdjacent();
  }

  TextSpan _materializeSpan(String text, TextStyle? effectiveBase) {
    final count = _segStarts.length;
    if (count == 0) {
      return TextSpan(text: '', style: effectiveBase);
    }
    if (count == 1) {
      final s = _segStarts[0];
      final e = _segEnds[0];
      final slice = s == 0 && e == text.length ? text : text.substring(s, e);
      final tokenStyle = _segStyles[0];
      if (tokenStyle == null) {
        return TextSpan(text: slice, style: effectiveBase);
      }
      final merged = effectiveBase == null
          ? tokenStyle
          : effectiveBase.merge(tokenStyle);
      return TextSpan(text: slice, style: merged);
    }
    final children = List<InlineSpan>.generate(count, (i) {
      final s = _segStarts[i];
      final e = _segEnds[i];
      return TextSpan(text: text.substring(s, e), style: _segStyles[i]);
    }, growable: false);
    return TextSpan(style: effectiveBase, children: children);
  }

  static bool _canBridgeStyle(TextStyle style) =>
      style.backgroundColor == null &&
      (style.decoration == null || style.decoration == TextDecoration.none);

  static bool _isAsciiSpaces(String text, int start, int end) {
    if (end <= start) {
      return false;
    }
    for (var i = start; i < end; i++) {
      if (text.codeUnitAt(i) != 0x20) {
        return false;
      }
    }
    return true;
  }

  static bool _containsBracket(String text, int start, int end) {
    for (var i = start; i < end; i++) {
      final u = text.codeUnitAt(i);
      if (u == 0x28 ||
          u == 0x29 ||
          u == 0x5B ||
          u == 0x5D ||
          u == 0x7B ||
          u == 0x7D) {
        return true;
      }
    }
    return false;
  }

  static bool _containsBracketHighlighted(
    Highlighted highlighted,
    int line,
    int len,
  ) {
    for (var i = 0; i < len; i++) {
      final u = highlighted.codeUnitAt(line, i);
      if (u == 0x28 ||
          u == 0x29 ||
          u == 0x5B ||
          u == 0x5D ||
          u == 0x7B ||
          u == 0x7D) {
        return true;
      }
    }
    return false;
  }

  static bool _containsBracketHighlighter(
    Highlighter highlighter,
    int line,
    int len,
  ) {
    for (var i = 0; i < len; i++) {
      final u = highlighter.codeUnitAt(line, i);
      if (u == 0x28 ||
          u == 0x29 ||
          u == 0x5B ||
          u == 0x5D ||
          u == 0x7B ||
          u == 0x7D) {
        return true;
      }
    }
    return false;
  }

  static int _scanBracketDepthRange(
    String text,
    int start,
    int end,
    int depth,
  ) {
    var d = depth;
    for (var i = start; i < end; i++) {
      final u = text.codeUnitAt(i);
      if (u == 0x28 || u == 0x5B || u == 0x7B) {
        d++;
      } else if (u == 0x29 || u == 0x5D || u == 0x7D) {
        if (d > 0) {
          d--;
        }
      }
    }
    return d;
  }

  static int _scanBracketDepthHighlighted(
    Highlighted highlighted,
    int line,
    int start,
    int end,
    int depth,
  ) {
    var d = depth;
    for (var i = start; i < end; i++) {
      final u = highlighted.codeUnitAt(line, i);
      if (u == 0x28 || u == 0x5B || u == 0x7B) {
        d++;
      } else if (u == 0x29 || u == 0x5D || u == 0x7D) {
        if (d > 0) {
          d--;
        }
      }
    }
    return d;
  }

  static int _scanBracketDepthHighlighter(
    Highlighter highlighter,
    int line,
    int start,
    int end,
    int depth,
  ) {
    var d = depth;
    for (var i = start; i < end; i++) {
      final u = highlighter.codeUnitAt(line, i);
      if (u == 0x28 || u == 0x5B || u == 0x7B) {
        d++;
      } else if (u == 0x29 || u == 0x5D || u == 0x7D) {
        if (d > 0) {
          d--;
        }
      }
    }
    return d;
  }
}

final class _RunCollector {
  final starts = <int>[];
  final ends = <int>[];
  final kinds = <int>[];
  var count = 0;

  void reset() {
    count = 0;
  }

  void add(int start, int end, int kindIndex) {
    if (count < starts.length) {
      starts[count] = start;
      ends[count] = end;
      kinds[count] = kindIndex;
    } else {
      starts.add(start);
      ends.add(end);
      kinds.add(kindIndex);
    }
    count++;
  }
}
