/// Drop-in `TextEditingController` backed by [EditableSourceDocument],
/// incremental [Highlighter], per-line and root `TextSpan` memoization, and
/// search/diagnostic overlays.
library;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../internal/catch_up.dart';
import '../internal/line_states.dart';
import '../span/language_spec.dart';
import '../span/line_overlay.dart';
import '../span/span_builder.dart';
import '../theme/glaze_theme.dart';
import '../theme/glaze_theme_data.dart';
import '../theme/presets.dart';
import 'glaze_search_controller.dart';

/// A [TextEditingController] providing incremental syntax highlighting inside
/// standard Flutter `TextField` / `EditableText` widgets.
///
/// Keystrokes compute a minimal UTF-16 prefix/suffix diff and apply it to an
/// [EditableSourceDocument]. Untouched lines reuse identical cached [TextSpan]
/// instances across single-line edits, and caret/selection moves reuse the
/// identical root [TextSpan] in O(1).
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

  // [Highlighter.corrections] that [_lineSpans] reflect.
  var _seenCorrections = 0;

  /// Number of unknown checkpoints lexed via `skipLine` per frame callback.
  final int checkpointsPerFrame;

  /// Whether ASCII spaces between identical foreground-only styles are merged.
  final bool bridgeSpaces;

  /// Overrides theme rainbow bracket behavior when non-null.
  final bool? rainbowBrackets;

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
    notifyListeners();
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
  TextSpan? cachedLineSpan(int line) =>
      line >= 0 && line < _lineSpans.length ? _lineSpans[line] : null;

  /// Updates the explicit theme override (pass `null` to read `GlazeTheme.of`).
  set theme(GlazeThemeData? next) {
    if (_themeOverride == next) {
      return;
    }
    _themeOverride = next;
    _invalidateAllSpans();
    notifyListeners();
  }

  /// Current explicit theme override, if any.
  GlazeThemeData? get theme => _themeOverride;

  /// Switches the highlighting language and invalidates cached line spans.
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
    _language = next;
    _highlighter = Highlighter(
      _language,
      _document,
      registry: _registry,
      onCorrected: _handleCorrected,
    );
    _seenCorrections = 0;
    // The highlighter has to learn of an edit first, as it did before.
    _document
      ..removeEditListener(_handleDocumentEdit)
      ..addEditListener(_handleDocumentEdit);
    _lineStates = LineStates(_document, _language, registry: _registry);
    _invalidateAllSpans();
    _scheduleCatchUp();
    notifyListeners();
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
    if (nextText != _syncedText) {
      _syncDocument(nextText);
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
    final inserted = prefix == newLen - suffix
        ? ''
        : nextText.substring(prefix, newLen - suffix);
    _document.replaceRange(prefix, oldEnd, inserted);
  }

  void _handleDocumentEdit(LineEdit edit) {
    _cachedRootSpan = null;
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
    // Nothing is known before the first build, so nothing is cached either.
    if (restyledEnd != null) {
      for (var i = edit.start + inserted; i < restyledEnd; i++) {
        _lineSpans[i] = null;
      }
    }
    // Overlays are keyed by line number, so shifted lines may gain or lose one.
    if (inserted != edit.end - edit.start &&
        (_searchController != null || _overlaysForLine != null)) {
      _overlaysStale = true;
    }
    _scheduleCatchUp();
  }

  void _handleCorrected(int startLine, int endLine) {
    if (_disposed) {
      return;
    }
    _seenCorrections++;
    _cachedRootSpan = null;
    final from = startLine.clamp(0, _lineSpans.length);
    final to = endLine.clamp(from, _lineSpans.length);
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
    if (_disposed || _catchUpScheduled || _highlighter.isCaughtUp) {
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
    if (!catchUpWithinBudget(_highlighter, checkpointsPerFrame)) {
      _scheduleCatchUp();
    }
  }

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
    if (searchOverlays != null &&
        searchOverlays.isNotEmpty &&
        extraOverlays != null &&
        extraOverlays.isNotEmpty) {
      return [...searchOverlays, ...extraOverlays];
    }
    if (searchOverlays != null && searchOverlays.isNotEmpty) {
      return searchOverlays;
    }
    return extraOverlays == null || extraOverlays.isEmpty
        ? null
        : extraOverlays;
  }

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
    if (_lineSpans.length != lineCount) {
      _cachedRootSpan = null;
      _lineSpans = List<TextSpan?>.filled(lineCount, null, growable: true);
      _lineStartDepths = List<int>.filled(lineCount, -1, growable: true);
      _lineEndDepths = List<int>.filled(lineCount, 0, growable: true);
      _lineOverlays = List<List<GlazeLineOverlay>?>.filled(
        lineCount,
        null,
        growable: true,
      );
      _lineLengths = List<int>.filled(lineCount, 0, growable: true);
    }
    _lineStates.ensureComputed();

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
    var offset = 0;
    var runningDepth = 0;
    for (var i = 0; i < lineCount; i++) {
      var span = _lineSpans[i];
      var rebuild = span == null || _lineStartDepths[i] != runningDepth;
      List<GlazeLineOverlay>? overlays;
      if (rebuild || _overlaysStale) {
        overlays = _overlaysAt(i, effectiveTheme);
        rebuild = rebuild || !listEquals(overlays, _lineOverlays[i]);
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
          rainbowBrackets: rainbowBrackets,
          initialBracketDepth: runningDepth,
        );
        span = built.span;
        _lineSpans[i] = span;
        _lineOverlays[i] = overlays;
        _lineLengths[i] = text.length;
        _lineStartDepths[i] = runningDepth;
        _lineEndDepths[i] = built.endBracketDepth;
      }
      final lineStartDepth = runningDepth;
      runningDepth = _lineEndDepths[i];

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
            priority: GlazeOverlayPriority.diagnostic,
            style: const TextStyle(decoration: TextDecoration.underline),
          );
          span = _spanBuilder.buildHighlighterLine(
            _highlighter,
            i,
            lineText: lineText,
            baseStyle: style,
            bridgeSpaces: bridgeSpaces,
            rainbowBrackets: rainbowBrackets,
            initialBracketDepth: lineStartDepth,
            overlays: baseOverlays == null || baseOverlays.isEmpty
                ? [composingOverlay]
                : [...baseOverlays, composingOverlay],
          );
        }
      }

      children.add(span!);
      // Line text excludes the carriage return, which the value still holds.
      offset += _lineLengths[i];
      final carriageReturn =
          offset < source.length && source.codeUnitAt(offset) == 0x0D;
      if (carriageReturn) {
        offset++;
      }
      if (i + 1 < lineCount) {
        children.add(
          carriageReturn
              ? const TextSpan(text: '\r\n')
              : const TextSpan(text: '\n'),
        );
        offset++;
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
