/// Drop-in `TextEditingController` backed by [EditableSourceDocument],
/// incremental [Highlighter], per-line and root `TextSpan` memoization, and
/// search/diagnostic overlays.
library;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../editing/bracket_match.dart';
import '../internal/bracket_checkpoints.dart';
import '../internal/catch_up.dart';
import '../internal/line_states.dart';
import '../internal/typing_state.dart';
import '../span/language_spec.dart';
import '../span/line_overlay.dart';
import '../span/span_builder.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';
import '../theme/presets.dart';
import '../theme/sub_themes.dart';
import 'glaze_search_controller.dart';

/// The state the typing formatters of [controller] share.
TypingState typingStateOf(GlazeEditingController controller) =>
    controller._typing ??= TypingState(controller.value);

/// A [TextEditingController] providing incremental syntax highlighting inside
/// standard Flutter `TextField` / `EditableText` widgets.
///
/// Keystrokes compute a minimal UTF-16 prefix/suffix diff and apply it to an
/// [EditableSourceDocument]. Untouched lines reuse identical cached [TextSpan]
/// instances across single-line edits, and caret/selection moves reuse the
/// identical root [TextSpan] in O(1).
///
/// With [matchBrackets] on, the bracket at the caret and its match are marked.
///
/// The layout of a text field is slow when a long text has many colored spans.
/// [coloredLines] limits the colors to a range of lines.
final class GlazeEditingController extends TextEditingController {
  /// Creates a controller initialized with [text] and language resolution
  /// arguments.
  GlazeEditingController({
    super.text,
    Language? language,
    String? path,
    String? fence,
    LanguageRegistry? registry,
    GlazeThemeData? theme,
    this._searchController,
    this._overlaysForLine,
    this.checkpointsPerFrame = defaultCheckpointsPerFrame,
    this.bridgeSpaces = true,
    this.rainbowBrackets,
    this._matchBrackets = false,
  }) : _registry = registry,
       _themeOverride = theme,
       _language = resolveGlazeLanguage(
         language: language,
         path: path,
         fence: fence,
         source: text,
         registry: registry,
       ),
       _syncedText = text ?? '',
       _document = EditableSourceDocument(text ?? '') {
    _highlighter = Highlighter(
      _language,
      _document,
      registry: _registry,
      onCorrected: _handleCorrected,
    );
    _spanBuilder = GlazeSpanBuilder(theme ?? GlazeThemes.dark);
    _lineSpans = List<TextSpan?>.filled(
      _document.lineCount,
      null,
      growable: true,
    );
    _lineStartDepths = List<int>.filled(
      _document.lineCount,
      -1,
      growable: true,
    );
    _lineEndDepths = List<int>.filled(
      _document.lineCount,
      0,
      growable: true,
    );
    _lineOverlays = List<List<GlazeLineOverlay>?>.filled(
      _document.lineCount,
      null,
      growable: true,
    );
    _lineLengths = List<int>.filled(_document.lineCount, 0, growable: true);
    _lineStates = LineStates(_document, _language, registry: _registry);
    _document.addEditListener(_handleDocumentEdit);
    _searchController?.addListener(_handleSearchChanged);
    addListener(_handleValueChanged);
  }

  /// Default number of checkpoints caught up per post-frame callback.
  static const defaultCheckpointsPerFrame = 8;

  final LanguageRegistry? _registry;
  Language _language;
  GlazeThemeData? _themeOverride;
  GlazeSearchController? _searchController;
  List<GlazeLineOverlay>? Function(int line)? _overlaysForLine;
  GlazeThemeData? _lastEffectiveTheme;
  TextStyle? _lastStyle;
  var _hasLastStyle = false;
  TextSpan? _cachedRootSpan;
  TextRange? _lastComposing;
  String _syncedText;
  final EditableSourceDocument _document;
  late Highlighter _highlighter;
  late final GlazeSpanBuilder _spanBuilder;
  late List<TextSpan?> _lineSpans;
  late List<int> _lineStartDepths;
  late List<int> _lineEndDepths;
  var _catchUpScheduled = false;
  var _notifyScheduled = false;
  var _disposed = false;
  late List<List<GlazeLineOverlay>?> _lineOverlays;
  late List<int> _lineLengths;
  late LineStates _lineStates;
  var _overlaysStale = false;
  var _refreshingSearch = false;

  // Made for the first typing formatter.
  TypingState? _typing;

  bool _matchBrackets;

  // The brackets that the cached line spans carry a mark for. An edit moves
  // them with their lines, and a line of `-1` was replaced.
  GlazeBracketPosition? _markedOpen;
  GlazeBracketPosition? _markedClose;

  // What the marked brackets were found for: the offsets of the brackets at
  // the caret, or `-1`, and the state of the highlighter. A version of `-1`
  // matches nothing.
  var _soughtFirst = -1;
  var _soughtSecond = -1;
  var _soughtVersion = -1;
  var _soughtCorrections = -1;

  // The style of the mark, made from [_markSource].
  TextStyle? _markSource;
  late TextStyle _markStyle;

  // [Highlighter.corrections] that [_lineSpans] reflect.
  var _seenCorrections = 0;

  ({int first, int last})? _coloredLines;

  // The line of the first entry of the per-line lists. Without a range they
  // hold every line, with one only the lines of the range.
  var _cacheStart = 0;

  // Bracket depths above the range, and whether the depth at its start is
  // still to be found.
  final _brackets = BracketCheckpoints();
  var _bracketsPending = false;

  // Lines at the top where a build finds the bracket depth even before the
  // highlighter is caught up: it guesses no line this close to the top, as a
  // leaf of the document holds at least 32 lines.
  static const int _linesNeverGuessed = Highlighter.defaultSpeculateAfter * 32;

  // Checkpoints of 64 lines that a build reads at most.
  static const _bracketCheckpointsPerBuild = 8;

  // A bracket depth that is not known yet. `-1` marks a line without one.
  static const _unknownDepth = -2;

  /// Number of unknown checkpoints lexed via `skipLine` per frame callback.
  final int checkpointsPerFrame;

  /// Whether ASCII spaces between identical foreground-only styles are merged.
  final bool bridgeSpaces;

  /// Overrides theme rainbow bracket behavior when non-null.
  final bool? rainbowBrackets;

  /// Whether the bracket at the caret and its match are marked with
  /// [GlazeOverlayTheme.matchingBracketStyle], at
  /// [GlazeOverlayPriority.matchingBracket]. Off by default.
  ///
  /// The brackets are those of [Language.editing] that are part of the code:
  /// see [findGlazeBrackets]. The one before the caret is tried first. Nothing
  /// is marked while text is selected, or where the match is more than
  /// [glazeBracketSearchLines] lines away. With [coloredLines], a bracket
  /// outside the range is not drawn.
  ///
  /// Only the colors, decoration and shadows of the style are painted: a
  /// weight, size, spacing or family would move the text as the caret moves.
  ///
  /// May be set while a frame is built, as [coloredLines] may.
  bool get matchBrackets => _matchBrackets;

  set matchBrackets(bool next) {
    if (_disposed || next == _matchBrackets) {
      return;
    }
    _matchBrackets = next;
    if (!next) {
      _mark(null);
      _soughtVersion = -1;
    }
    _cachedRootSpan = null;
    _scheduleNotify();
  }

  /// The lines to color, from `first` through `last`, or `null` for all.
  ///
  /// With a range, the text above it is one plain span and the text below it
  /// another, and building spans after a key or a move of the range walks the
  /// lines of the range alone. Search matches and other overlays are not drawn
  /// outside the range, and [overlaysForLine] is not asked about those lines.
  /// The composing underline is drawn anywhere.
  ///
  /// Lines past the end of the text count as its last line, a negative `first`
  /// as `0`, and a `last` above `first` as `first`. The value stays as set, so
  /// a text that grows again is colored as far as it was.
  ///
  /// Far below the top of a long text, colors can take a few frames to become
  /// right, and rainbow brackets stay plain until the nesting depth at the
  /// start of the range is known.
  ///
  /// May be set while a frame is built; listeners then hear of it after the
  /// frame.
  ({int first, int last})? get coloredLines => _coloredLines;

  set coloredLines(({int first, int last})? next) {
    if (_disposed || next == _coloredLines) {
      return;
    }
    final wasRanged = _coloredLines != null;
    _coloredLines = next;
    _bracketsPending = false; // the next build tells
    if (next == null) {
      _resizeCache(0, _document.lineCount);
    } else {
      if (!wasRanged) {
        // Its states cover every line, which a range must not pay for.
        _lineStates = LineStates(_document, _language, registry: _registry);
      }
      final (first, last) = _window(next);
      if (wasRanged &&
          first == _cacheStart &&
          last - first + 1 == _lineSpans.length) {
        return; // the same lines, once clamped to the text
      }
      _resizeCache(first, last - first + 1);
    }
    _cachedRootSpan = null;
    _scheduleNotify();
  }

  /// Active highlighting language.
  Language get language => _language;

  /// Backing mutable source document kept in sync with [value].
  EditableSourceDocument get document => _document;

  /// Incremental highlighter attached to [document].
  Highlighter get highlighter => _highlighter;

  /// Attached search controller supplying match highlight overlays, if any.
  GlazeSearchController? get searchController => _searchController;

  set searchController(GlazeSearchController? next) {
    if (identical(_searchController, next)) {
      return;
    }
    _searchController?.removeListener(_handleSearchChanged);
    _searchController = next;
    _searchController?.addListener(_handleSearchChanged);
    _handleSearchChanged();
  }

  /// Callback returning custom per-line overlays (for example diagnostics).
  List<GlazeLineOverlay>? Function(int line)? get overlaysForLine =>
      _overlaysForLine;

  set overlaysForLine(List<GlazeLineOverlay>? Function(int line)? next) {
    if (identical(_overlaysForLine, next)) {
      return;
    }
    _overlaysForLine = next;
    _invalidateAllSpans();
    _scheduleNotify();
  }

  /// Invalidates cached line and root spans after external overlay data
  /// changes.
  void invalidateOverlays() {
    if (_disposed) {
      return;
    }
    _invalidateAllSpans();
    _scheduleNotify();
  }

  /// Cached [TextSpan] for [line], or `null` if not yet built or invalidated.
  @visibleForTesting
  TextSpan? cachedLineSpan(int line) {
    final at = line - _cacheStart;
    return at >= 0 && at < _lineSpans.length ? _lineSpans[at] : null;
  }

  /// Updates the explicit theme override (pass `null` to read `GlazeTheme.of`).
  ///
  /// May be set while a frame is built, as [coloredLines] may.
  set theme(GlazeThemeData? next) {
    if (_themeOverride == next) {
      return;
    }
    _themeOverride = next;
    _invalidateAllSpans();
    _scheduleNotify();
  }

  /// Current explicit theme override, if any.
  GlazeThemeData? get theme => _themeOverride;

  /// Switches the highlighting language and invalidates cached line spans.
  ///
  /// May be called while a frame is built, as [coloredLines] may be set.
  void setLanguage({
    Language? language,
    String? path,
    String? fence,
    String? firstLine,
  }) {
    if (_disposed) {
      return;
    }
    final next = resolveGlazeLanguage(
      language: language,
      path: path,
      fence: fence,
      firstLine: firstLine,
      source: firstLine == null ? _syncedText : null,
      registry: _registry,
    );
    if (identical(next, _language)) {
      return;
    }
    _highlighter.dispose();
    _typing?.drop();
    _language = next;
    _highlighter = Highlighter(
      _language,
      _document,
      registry: _registry,
      onCorrected: _handleCorrected,
    );
    _seenCorrections = 0;
    _soughtVersion = -1;
    // The highlighter has to learn of an edit first, as it did before.
    _document
      ..removeEditListener(_handleDocumentEdit)
      ..addEditListener(_handleDocumentEdit);
    _lineStates = LineStates(_document, _language, registry: _registry);
    _brackets.reset();
    _invalidateAllSpans();
    _scheduleCatchUp();
    _scheduleNotify();
  }

  void _handleSearchChanged() {
    if (_disposed) {
      return;
    }
    // Only the lines whose overlays differ are rebuilt.
    _cachedRootSpan = null;
    _overlaysStale = true;
    // The change of the text that refreshed the search is being reported now.
    if (!_refreshingSearch) {
      _scheduleNotify();
    }
  }

  void _handleValueChanged() {
    if (_disposed) {
      return;
    }
    final nextText = value.text;
    final changed = nextText != _syncedText;
    if (changed) {
      _syncDocument(nextText);
    }
    _typing?.valueChanged(value);
    if (changed) {
      final search = _searchController;
      if (search == null || search.query.isEmpty) {
        return;
      }
      if (_isBuilding) {
        _overlaysStale = true;
        refreshInBuild(search);
      } else {
        _refreshingSearch = true;
        try {
          search.refresh();
        } finally {
          _refreshingSearch = false;
        }
      }
    }
  }

  void _syncDocument(String nextText) {
    final oldText = _syncedText;
    final oldLen = oldText.length;
    final newLen = nextText.length;
    final minLen = oldLen < newLen ? oldLen : newLen;

    var prefix = 0;
    while (prefix < minLen &&
        oldText.codeUnitAt(prefix) == nextText.codeUnitAt(prefix)) {
      prefix++;
    }
    if (prefix > 0 && (oldText.codeUnitAt(prefix - 1) & 0xFC00) == 0xD800) {
      prefix--;
    }
    var suffix = 0;
    while (suffix < minLen - prefix &&
        oldText.codeUnitAt(oldLen - 1 - suffix) ==
            nextText.codeUnitAt(newLen - 1 - suffix)) {
      suffix++;
    }
    if (suffix > 0 &&
        (oldText.codeUnitAt(oldLen - suffix) & 0xFC00) == 0xDC00) {
      suffix--;
    }

    _syncedText = nextText;
    final oldEnd = oldLen - suffix;
    _typing?.follow(
      oldText,
      nextText,
      prefix,
      oldEnd,
      newLen - suffix,
      value.selection,
    );
    final inserted = prefix == newLen - suffix
        ? ''
        : nextText.substring(prefix, newLen - suffix);
    _document.replaceRange(prefix, oldEnd, inserted);
  }

  void _handleDocumentEdit(LineEdit edit) {
    _cachedRootSpan = null;
    _brackets.invalidateFrom(edit.start);
    if (_markedOpen != null) {
      _markedOpen = _moved(_markedOpen!, edit);
      _markedClose = _moved(_markedClose!, edit);
    }
    if (_coloredLines != null) {
      // No states are kept, so every line from the edit down is built again.
      // The range bounds how many those are.
      final from = edit.start - _cacheStart;
      if (from < _lineSpans.length) {
        _lineSpans.fillRange(from < 0 ? 0 : from, _lineSpans.length);
      }
      _scheduleCatchUp();
      return;
    }
    final restyledEnd = _lineStates.apply(edit);
    final inserted = edit.inserted;
    _lineSpans.replaceRange(
      edit.start,
      edit.end,
      List<TextSpan?>.filled(inserted, null),
    );
    _lineStartDepths.replaceRange(
      edit.start,
      edit.end,
      List<int>.filled(inserted, -1),
    );
    _lineEndDepths.replaceRange(
      edit.start,
      edit.end,
      List<int>.filled(inserted, 0),
    );
    _lineOverlays.replaceRange(
      edit.start,
      edit.end,
      List<List<GlazeLineOverlay>?>.filled(inserted, null),
    );
    _lineLengths.replaceRange(
      edit.start,
      edit.end,
      List<int>.filled(inserted, 0),
    );
    // The states are unknown until a build computes them, and spans may be
    // cached all the same, kept from a range. Any below the edit may be stale.
    final end = restyledEnd ?? _lineSpans.length;
    for (var i = edit.start + inserted; i < end; i++) {
      _lineSpans[i] = null;
    }
    // Overlays are keyed by line number, so shifted lines may gain or lose one.
    if (inserted != edit.end - edit.start &&
        (_searchController != null || _overlaysForLine != null)) {
      _overlaysStale = true;
    }
    _scheduleCatchUp();
  }

  static GlazeBracketPosition _moved(GlazeBracketPosition at, LineEdit edit) {
    if (at.line < edit.start) {
      return at;
    }
    final line = at.line < edit.end
        ? -1
        : at.line + edit.inserted - (edit.end - edit.start);
    return (line: line, column: at.column);
  }

  /// Finds the brackets at the caret, and has the lines of the old and the new
  /// pair built again where they differ.
  void _findBrackets() {
    final selection = value.selection;
    if (!selection.isValid ||
        !selection.isCollapsed ||
        selection.start > _document.length) {
      _soughtVersion = -1;
      _mark(null);
      return;
    }
    final line = _document.lineAt(selection.start);
    final start = _document.lineStart(line);
    final column = selection.start - start;
    final before = isGlazeBracket(_highlighter, line, column - 1);
    final after = isGlazeBracket(_highlighter, line, column);
    if (!before && !after) {
      _soughtVersion = -1;
      _mark(null);
      return;
    }
    final first = before ? selection.start - 1 : selection.start;
    final second = before && after ? selection.start : -1;
    final version = _highlighter.version;
    final corrections = _highlighter.corrections;
    if (first == _soughtFirst &&
        second == _soughtSecond &&
        version == _soughtVersion &&
        corrections == _soughtCorrections) {
      return;
    }
    _soughtFirst = first;
    _soughtSecond = second;
    _soughtVersion = version;
    // As before the search, which may find a guess wrong.
    _soughtCorrections = corrections;
    _mark(findGlazeBrackets(_highlighter, line, column));
    // The search may have read guesses, which catch-up corrects.
    _scheduleCatchUp();
  }

  void _mark(GlazeBracketPair? pair) {
    final open = pair?.open;
    final close = pair?.close;
    if (open != _markedOpen) {
      _dropSpan(_markedOpen);
      _dropSpan(open);
      _markedOpen = open;
    }
    if (close != _markedClose) {
      _dropSpan(_markedClose);
      _dropSpan(close);
      _markedClose = close;
    }
  }

  /// Has the line of [bracket] built again, if a span of it is kept.
  void _dropSpan(GlazeBracketPosition? bracket) {
    if (bracket == null || bracket.line < 0) {
      return;
    }
    _cachedRootSpan = null;
    final at = bracket.line - _cacheStart;
    if (at >= 0 && at < _lineSpans.length) {
      _lineSpans[at] = null;
    }
  }

  /// [style] without what would change the width of a bracket.
  TextStyle _paintOnly(TextStyle style) {
    if (!identical(style, _markSource)) {
      _markSource = style;
      _markStyle = TextStyle(
        color: style.color,
        backgroundColor: style.backgroundColor,
        foreground: style.foreground,
        background: style.background,
        decoration: style.decoration,
        decorationColor: style.decorationColor,
        decorationStyle: style.decorationStyle,
        decorationThickness: style.decorationThickness,
        shadows: style.shadows,
      );
    }
    return _markStyle;
  }

  void _handleCorrected(int startLine, int endLine) {
    if (_disposed) {
      return;
    }
    _seenCorrections++;
    _cachedRootSpan = null;
    _brackets.invalidateFrom(startLine);
    final from = (startLine - _cacheStart).clamp(0, _lineSpans.length);
    final to = (endLine - _cacheStart).clamp(from, _lineSpans.length);
    for (var i = from; i < to; i++) {
      _lineSpans[i] = null;
      _lineStartDepths[i] = -1;
    }
    _scheduleNotify();
  }

  void _invalidateAllSpans() {
    _cachedRootSpan = null;
    for (var i = 0; i < _lineSpans.length; i++) {
      _lineSpans[i] = null;
      _lineStartDepths[i] = -1;
      _lineEndDepths[i] = 0;
    }
  }

  void _scheduleCatchUp() {
    if (_disposed ||
        _catchUpScheduled ||
        (_highlighter.isCaughtUp && !_bracketsPending)) {
      return;
    }
    _catchUpScheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback(_runCatchUpFrame)
      ..ensureVisualUpdate();
  }

  void _runCatchUpFrame(Duration _) {
    _catchUpScheduled = false;
    if (_disposed) {
      return;
    }
    if (!_highlighter.isCaughtUp) {
      catchUpWithinBudget(_highlighter, checkpointsPerFrame);
    } else if (_bracketsPending) {
      _advanceBrackets();
    }
    _scheduleCatchUp();
  }

  /// Reads bracket depths towards the start of the range, for about four
  /// milliseconds, and rebuilds once it is reached.
  void _advanceBrackets() {
    final range = _coloredLines!;
    final (first, _) = _window(range);
    final watch = Stopwatch()..start();
    while (!_brackets.covers(first) && watch.elapsedMicroseconds < 4000) {
      _brackets.advance(_spanBuilder, first + 1, 1, null, _highlighter);
    }
    if (_brackets.covers(first)) {
      _bracketsPending = false;
      _cachedRootSpan = null;
      _scheduleNotify();
    }
  }

  /// The bracket depth at the start of line [first], or [_unknownDepth].
  int _depthBefore(int first) {
    if (!_brackets.covers(first) &&
        (first < _linesNeverGuessed || _highlighter.isCaughtUp)) {
      _brackets.advance(
        _spanBuilder,
        first + 1,
        _bracketCheckpointsPerBuild,
        null,
        _highlighter,
      );
    }
    _bracketsPending = !_brackets.covers(first);
    if (_bracketsPending) {
      return _unknownDepth;
    }
    final depth = _brackets.depthBefore(
      _spanBuilder,
      first,
      null,
      _highlighter,
    );
    // A range that moves down a line reads that line alone.
    _brackets.recordCursor(first - 1, depth);
    return depth;
  }

  /// First and last line of [range], clamped to the text.
  (int, int) _window(({int first, int last}) range) {
    final end = _document.lineCount - 1;
    final first = range.first < 0 ? 0 : (range.first > end ? end : range.first);
    final last = range.last < first
        ? first
        : (range.last > end ? end : range.last);
    return (first, last);
  }

  /// Makes the per-line lists hold [length] lines from [start] on, keeping
  /// what they know about those lines.
  void _resizeCache(int start, int length) {
    if (start == _cacheStart && length == _lineSpans.length) {
      return;
    }
    final spans = List<TextSpan?>.filled(length, null, growable: true);
    final startDepths = List<int>.filled(length, -1, growable: true);
    final endDepths = List<int>.filled(length, 0, growable: true);
    final overlays = List<List<GlazeLineOverlay>?>.filled(
      length,
      null,
      growable: true,
    );
    final lengths = List<int>.filled(length, 0, growable: true);
    final from = start > _cacheStart ? start : _cacheStart;
    final end = start + length;
    final oldEnd = _cacheStart + _lineSpans.length;
    final to = end < oldEnd ? end : oldEnd;
    if (from < to) {
      final at = from - start;
      final upTo = to - start;
      final skip = from - _cacheStart;
      spans.setRange(at, upTo, _lineSpans, skip);
      startDepths.setRange(at, upTo, _lineStartDepths, skip);
      endDepths.setRange(at, upTo, _lineEndDepths, skip);
      overlays.setRange(at, upTo, _lineOverlays, skip);
      lengths.setRange(at, upTo, _lineLengths, skip);
    }
    _cacheStart = start;
    _lineSpans = spans;
    _lineStartDepths = startDepths;
    _lineEndDepths = endDepths;
    _lineOverlays = overlays;
    _lineLengths = lengths;
  }

  /// The text `[from, to)` outside the range as one span of [style], with the
  /// part [composing] covers underlined.
  TextSpan _plainSpan(
    int from,
    int to,
    TextStyle? style,
    TextRange? composing,
  ) {
    final source = _syncedText;
    if (composing != null &&
        composing.isNormalized &&
        composing.start < to &&
        composing.end > from) {
      var start = composing.start < from ? from : composing.start;
      var end = composing.end > to ? to : composing.end;
      if (_splitsPair(source, start)) {
        start--;
      }
      if (_splitsPair(source, end)) {
        end++;
      }
      return TextSpan(
        style: style,
        children: [
          TextSpan(text: source.substring(from, start)),
          TextSpan(
            text: source.substring(start, end),
            style: const TextStyle(decoration: TextDecoration.underline),
          ),
          TextSpan(text: source.substring(end, to)),
        ],
      );
    }
    return TextSpan(text: source.substring(from, to), style: style);
  }

  static bool _splitsPair(String text, int index) =>
      index > 0 &&
      index < text.length &&
      (text.codeUnitAt(index) & 0xFC00) == 0xDC00 &&
      (text.codeUnitAt(index - 1) & 0xFC00) == 0xD800;

  /// Whether a frame is being built, when listeners may not be marked dirty.
  static bool get _isBuilding {
    final phase = SchedulerBinding.instance.schedulerPhase;
    return phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks;
  }

  void _scheduleNotify() {
    if (_disposed || _notifyScheduled) {
      return;
    }
    if (_isBuilding) {
      _notifyScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _notifyScheduled = false;
        if (!_disposed) {
          notifyListeners();
        }
      });
    } else {
      notifyListeners();
    }
  }

  List<GlazeLineOverlay>? _overlaysAt(int line, GlazeThemeData theme) {
    final searchOverlays = _searchController?.overlaysForLine(
      line,
      theme.overlays,
    );
    final extraOverlays = _overlaysForLine?.call(line);
    var overlays = searchOverlays;
    if (overlays == null || overlays.isEmpty) {
      overlays = extraOverlays;
    } else if (extraOverlays != null && extraOverlays.isNotEmpty) {
      overlays = [...overlays, ...extraOverlays];
    }
    final open = _markedOpen;
    final close = _markedClose;
    if (open?.line == line || close?.line == line) {
      final style = _paintOnly(theme.overlays.matchingBracketStyle);
      return [
        ...?overlays,
        if (open != null && open.line == line) _markAt(open.column, style),
        if (close != null && close.line == line) _markAt(close.column, style),
      ];
    }
    return overlays == null || overlays.isEmpty ? null : overlays;
  }

  static GlazeLineOverlay _markAt(int column, TextStyle style) =>
      GlazeLineOverlay(
        start: column,
        end: column + 1,
        priority: GlazeOverlayPriority.matchingBracket,
        style: style,
      );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    required bool withComposing,
    TextStyle? style,
  }) {
    final nextText = value.text;
    if (nextText != _syncedText) {
      _syncDocument(nextText);
    }
    if (_seenCorrections != _highlighter.corrections) {
      // An edit gave guesses up. The states of these lines may be the same as
      // before, but their spans may come from a guess.
      _seenCorrections = _highlighter.corrections;
      _cachedRootSpan = null;
      _lineSpans.fillRange(0, _lineSpans.length);
    }

    final effectiveTheme = _themeOverride ?? GlazeTheme.of(context);
    final styleChanged = !_hasLastStyle || _lastStyle != style;
    if (_lastEffectiveTheme != effectiveTheme || styleChanged) {
      _lastEffectiveTheme = effectiveTheme;
      _lastStyle = style;
      _hasLastStyle = true;
      _spanBuilder.updateTheme(effectiveTheme);
      _invalidateAllSpans();
    }

    final lineCount = _document.lineCount;
    final range = _coloredLines;
    var first = 0;
    var last = lineCount - 1;
    if (range == null) {
      if (_lineSpans.length != lineCount) {
        _cachedRootSpan = null;
        _resizeCache(0, lineCount);
      }
      _lineStates.ensureComputed();
    } else {
      (first, last) = _window(range);
      if (first != _cacheStart || last - first + 1 != _lineSpans.length) {
        _cachedRootSpan = null;
        _resizeCache(first, last - first + 1);
      }
    }

    if (_matchBrackets) {
      _findBrackets();
    }

    final composing =
        withComposing && value.composing.isValid && !value.composing.isCollapsed
        ? value.composing
        : null;

    final cachedRoot = _cachedRootSpan;
    if (cachedRoot != null && _lastComposing == composing) {
      return cachedRoot;
    }

    final corrections = _highlighter.corrections;
    final children = <InlineSpan>[];
    final source = _syncedText;
    final plainStyle = style ?? effectiveTheme.textStyle;
    var offset = 0;
    var runningDepth = 0;
    if (first > 0) {
      offset = _document.lineStart(first);
      children.add(_plainSpan(0, offset, plainStyle, composing));
      final palette = effectiveTheme.rainbowBrackets;
      if (palette != null && (rainbowBrackets ?? true)) {
        runningDepth = _depthBefore(first);
      }
    }
    for (var i = first; i <= last; i++) {
      final at = i - _cacheStart;
      var span = _lineSpans[at];
      var rebuild = span == null || _lineStartDepths[at] != runningDepth;
      List<GlazeLineOverlay>? overlays;
      if (rebuild || _overlaysStale) {
        overlays = _overlaysAt(i, effectiveTheme);
        rebuild = rebuild || !listEquals(overlays, _lineOverlays[at]);
      }
      if (rebuild) {
        final text = _document.line(i);
        final built = _spanBuilder.buildHighlighterLineWithBrackets(
          _highlighter,
          i,
          lineText: text,
          baseStyle: style,
          overlays: overlays,
          bridgeSpaces: bridgeSpaces,
          rainbowBrackets: runningDepth == _unknownDepth
              ? false
              : rainbowBrackets,
          initialBracketDepth: runningDepth,
        );
        span = built.span;
        _lineSpans[at] = span;
        _lineOverlays[at] = overlays;
        _lineLengths[at] = text.length;
        _lineStartDepths[at] = runningDepth;
        _lineEndDepths[at] = built.endBracketDepth;
      }
      final lineStartDepth = runningDepth;
      runningDepth = _lineEndDepths[at];

      if (composing != null) {
        final lineStart = _document.lineStart(i);
        final lineText = _document.line(i);
        final lineEnd = lineStart + lineText.length;
        if (composing.start < lineEnd && composing.end > lineStart) {
          final localStart = composing.start <= lineStart
              ? 0
              : composing.start - lineStart;
          final localEnd = composing.end >= lineEnd
              ? lineText.length
              : composing.end - lineStart;
          final baseOverlays = _overlaysAt(i, effectiveTheme);
          final composingOverlay = GlazeLineOverlay(
            start: localStart,
            end: localEnd,
            // Above the mark of a bracket, whose style may have a decoration.
            priority: _matchBrackets
                ? GlazeOverlayPriority.matchingBracket
                : GlazeOverlayPriority.diagnostic,
            style: const TextStyle(decoration: TextDecoration.underline),
          );
          span = _spanBuilder.buildHighlighterLine(
            _highlighter,
            i,
            lineText: lineText,
            baseStyle: style,
            bridgeSpaces: bridgeSpaces,
            rainbowBrackets: lineStartDepth == _unknownDepth
                ? false
                : rainbowBrackets,
            initialBracketDepth: lineStartDepth,
            overlays: baseOverlays == null || baseOverlays.isEmpty
                ? [composingOverlay]
                : [...baseOverlays, composingOverlay],
          );
        }
      }

      children.add(span!);
      // Line text excludes the carriage return, which the value still holds.
      offset += _lineLengths[at];
      final carriageReturn =
          offset < source.length && source.codeUnitAt(offset) == 0x0D;
      if (i < last) {
        children.add(
          carriageReturn
              ? const TextSpan(text: '\r\n')
              : const TextSpan(text: '\n'),
        );
        offset += carriageReturn ? 2 : 1;
      } else if (i + 1 < lineCount) {
        children.add(
          _plainSpan(offset, source.length, plainStyle, composing),
        );
      } else if (carriageReturn) {
        children.add(const TextSpan(text: '\r'));
      }
    }
    _overlaysStale = false;

    final root = TextSpan(style: style, children: children);
    _lastComposing = composing;
    if (corrections == _highlighter.corrections) {
      _cachedRootSpan = root;
    } // Otherwise lines that are in it already may have been corrected.
    if (range != null) {
      // Lines far down may be guesses, which catch-up corrects.
      _scheduleCatchUp();
    }
    return root;
  }

  @override
  void dispose() {
    if (!_disposed) {
      _disposed = true;
      removeListener(_handleValueChanged);
      _searchController?.removeListener(_handleSearchChanged);
      _document.removeEditListener(_handleDocumentEdit);
      _highlighter.dispose();
    }
    super.dispose();
  }
}
