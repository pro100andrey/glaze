/// Drop-in `TextEditingController` backed by [EditableSourceDocument],
/// incremental [Highlighter], per-line and root `TextSpan` memoization, and
/// search/diagnostic overlays.
library;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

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
  var _wasCaughtUpBeforeEdit = true;
  var _dirtyAfterLine = -1;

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
    _invalidateAllSpans();
    _scheduleNotify();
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
    _invalidateAllSpans();
    _scheduleCatchUp();
    notifyListeners();
  }

  void _handleSearchChanged() {
    if (_disposed) {
      return;
    }
    _invalidateAllSpans();
    _scheduleNotify();
  }

  void _handleValueChanged() {
    if (_disposed) {
      return;
    }
    final nextText = value.text;
    if (nextText != _syncedText) {
      _syncDocument(nextText);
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
    _wasCaughtUpBeforeEdit = _highlighter.isCaughtUp;
    final oldEnd = oldLen - suffix;
    final inserted = prefix == newLen - suffix
        ? ''
        : nextText.substring(prefix, newLen - suffix);
    _document.replaceRange(prefix, oldEnd, inserted);
  }

  void _handleDocumentEdit(LineEdit edit) {
    _cachedRootSpan = null;
    final removed = edit.end - edit.start;
    if (removed == 1 && edit.inserted == 1 && edit.start < _lineSpans.length) {
      _lineSpans[edit.start] = null;
      _lineStartDepths[edit.start] = -1;
      _dirtyAfterLine = edit.start;
    } else {
      final safeStart = edit.start.clamp(0, _lineSpans.length);
      final safeEnd = edit.end.clamp(safeStart, _lineSpans.length);
      _lineSpans.replaceRange(
        safeStart,
        safeEnd,
        List<TextSpan?>.filled(edit.inserted, null),
      );
      _lineStartDepths.replaceRange(
        safeStart,
        safeEnd,
        List<int>.filled(edit.inserted, -1),
      );
      _lineEndDepths.replaceRange(
        safeStart,
        safeEnd,
        List<int>.filled(edit.inserted, 0),
      );
      _dirtyAfterLine = safeStart + edit.inserted - 1;
    }
    _scheduleCatchUp();
  }

  void _handleCorrected(int startLine, int endLine) {
    if (_disposed) {
      return;
    }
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
    SchedulerBinding.instance.addPostFrameCallback(_runCatchUpFrame);
  }

  void _runCatchUpFrame(Duration _) {
    _catchUpScheduled = false;
    if (_disposed) {
      return;
    }
    final done = _highlighter.catchUp(checkpointsPerFrame);
    if (!done) {
      _scheduleCatchUp();
    } else if (!_wasCaughtUpBeforeEdit) {
      _wasCaughtUpBeforeEdit = true;
    }
  }

  void _scheduleNotify() {
    if (_disposed || _notifyScheduled) {
      return;
    }
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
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
    return extraOverlays;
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
    }

    if (_dirtyAfterLine >= 0 && _dirtyAfterLine < lineCount) {
      _cachedRootSpan = null;
      final dirty = _dirtyAfterLine;
      _dirtyAfterLine = -1;
      final dirtyStartDepth = dirty == 0
          ? 0
          : (_lineStartDepths[dirty - 1] >= 0 ? _lineEndDepths[dirty - 1] : 0);
      final dirtyBuilt = _spanBuilder.buildHighlighterLineWithBrackets(
        _highlighter,
        dirty,
        lineText: _document.line(dirty),
        baseStyle: style,
        overlays: _overlaysAt(dirty, effectiveTheme),
        bridgeSpaces: bridgeSpaces,
        rainbowBrackets: rainbowBrackets,
        initialBracketDepth: dirtyStartDepth,
      );
      _lineSpans[dirty] = dirtyBuilt.span;
      _lineStartDepths[dirty] = dirtyStartDepth;
      _lineEndDepths[dirty] = dirtyBuilt.endBracketDepth;
      if (!_highlighter.isCaughtUp || !_wasCaughtUpBeforeEdit) {
        for (var i = dirty + 1; i < lineCount; i++) {
          _lineSpans[i] = null;
          _lineStartDepths[i] = -1;
        }
        _scheduleCatchUp();
      } else {
        for (var i = dirty + 1; i < lineCount; i++) {
          final existing = _lineSpans[i];
          if (existing == null) {
            continue;
          }
          final text = _document.line(i);
          final priorStartDepth = _lineStartDepths[i];
          final priorEndDepth = _lineEndDepths[i];
          final nextStartDepth = _lineEndDepths[i - 1];
          final rebuilt = _spanBuilder.buildHighlighterLineWithBrackets(
            _highlighter,
            i,
            lineText: text,
            baseStyle: style,
            overlays: _overlaysAt(i, effectiveTheme),
            bridgeSpaces: bridgeSpaces,
            rainbowBrackets: rainbowBrackets,
            initialBracketDepth: nextStartDepth,
          );
          if (text.isNotEmpty &&
              priorStartDepth == nextStartDepth &&
              rebuilt.span == existing &&
              rebuilt.endBracketDepth == priorEndDepth) {
            break;
          }
          _lineSpans[i] = rebuilt.span;
          _lineStartDepths[i] = nextStartDepth;
          _lineEndDepths[i] = rebuilt.endBracketDepth;
        }
      }
      _wasCaughtUpBeforeEdit = _highlighter.isCaughtUp;
    }

    final composing =
        withComposing && value.composing.isValid && !value.composing.isCollapsed
        ? value.composing
        : null;

    final cachedRoot = _cachedRootSpan;
    if (cachedRoot != null && _lastComposing == composing) {
      return cachedRoot;
    }

    final children = List<InlineSpan>.filled(
      lineCount == 0 ? 1 : lineCount * 2 - 1,
      const TextSpan(text: '\n'),
    );

    var write = 0;
    var runningDepth = 0;
    for (var i = 0; i < lineCount; i++) {
      var span = _lineSpans[i];
      if (span == null || _lineStartDepths[i] != runningDepth) {
        final built = _spanBuilder.buildHighlighterLineWithBrackets(
          _highlighter,
          i,
          lineText: _document.line(i),
          baseStyle: style,
          overlays: _overlaysAt(i, effectiveTheme),
          bridgeSpaces: bridgeSpaces,
          rainbowBrackets: rainbowBrackets,
          initialBracketDepth: runningDepth,
        );
        span = built.span;
        _lineSpans[i] = span;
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

      children[write++] = span;
      if (i + 1 < lineCount) {
        write++;
      }
    }

    final root = TextSpan(style: style, children: children);
    _lastComposing = composing;
    _cachedRootSpan = root;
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
