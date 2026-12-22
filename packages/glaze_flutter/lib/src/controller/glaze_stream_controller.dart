/// Incremental streaming controller backed by [EditableSourceDocument] and
/// [Highlighter].
library;

import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../span/language_spec.dart';

/// Feeds streamed code chunks (for example from an LLM response or live log)
/// into an [EditableSourceDocument] and [Highlighter] without re-lexing
/// finished lines.
final class GlazeStreamController extends ChangeNotifier {
  /// Creates a streaming controller initialized with [initialText].
  GlazeStreamController({
    Language? language,
    String? path,
    String? fence,
    String? firstLine,
    LanguageRegistry? registry,
    String initialText = '',
    int checkpointInterval = Highlighter.defaultCheckpointInterval,
    int cachedLines = Highlighter.defaultCachedLines,
  }) : _registry = registry,
       _language = resolveGlazeLanguage(
         language: language,
         path: path,
         fence: fence,
         firstLine: firstLine,
         source: firstLine == null ? initialText : null,
         registry: registry,
       ),
       _document = EditableSourceDocument(initialText),
       _snapshot = initialText {
    _highlighter = Highlighter(
      _language,
      _document,
      registry: _registry,
      checkpointInterval: checkpointInterval,
      cachedLines: cachedLines,
    );
  }

  final LanguageRegistry? _registry;
  Language _language;
  final EditableSourceDocument _document;
  late Highlighter _highlighter;
  String? _snapshot;
  var _version = 0;
  var _disposed = false;

  /// Active language used for highlighting.
  Language get language => _language;

  /// Backing mutable source document.
  EditableSourceDocument get document => _document;

  /// Incremental highlighter attached to [document].
  Highlighter get highlighter => _highlighter;

  /// Current number of lines in [document].
  int get lineCount => _document.lineCount;

  /// Full accumulated text currently stored in [document].
  String get text => _snapshot ?? _document.text;

  /// Monotonically incremented counter bumped on every text or language update.
  int get version => _version;

  /// Appends [chunk] to the end of the stream incrementally.
  void append(String chunk) {
    if (_disposed || chunk.isEmpty) {
      return;
    }
    _document.insert(_document.length, chunk);
    _snapshot = null;
    _version++;
    notifyListeners();
  }

  /// Replaces the streamed text with [accumulated], taking an O(suffix)
  /// append fast path when [accumulated] extends the previous snapshot.
  void setText(String accumulated) {
    if (_disposed) {
      return;
    }
    final prev = _snapshot;
    if (prev != null) {
      if (accumulated.length == prev.length &&
          _matchesPrefix(prev, accumulated)) {
        return;
      }
      if (accumulated.length > prev.length &&
          _matchesPrefix(prev, accumulated)) {
        _document.insert(prev.length, accumulated.substring(prev.length));
        _snapshot = accumulated;
        _version++;
        notifyListeners();
        return;
      }
    } else {
      final current = _document.text;
      if (accumulated.length == current.length &&
          _matchesPrefix(current, accumulated)) {
        _snapshot = accumulated;
        return;
      }
      if (accumulated.length > current.length &&
          _matchesPrefix(current, accumulated)) {
        _document.insert(current.length, accumulated.substring(current.length));
        _snapshot = accumulated;
        _version++;
        notifyListeners();
        return;
      }
    }
    _document.replaceRange(0, _document.length, accumulated);
    _snapshot = accumulated;
    _version++;
    notifyListeners();
  }

  /// Clears all streamed text.
  void clear() {
    if (_disposed || _document.length == 0) {
      return;
    }
    _document.replaceRange(0, _document.length, '');
    _snapshot = '';
    _version++;
    notifyListeners();
  }

  /// Changes the highlighting language without discarding accumulated text.
  void setLanguage({
    Language? language,
    String? path,
    String? fence,
    String? firstLine,
  }) {
    if (_disposed) {
      return;
    }
    final hasShebang =
        firstLine == null &&
        _document.lineCount > 0 &&
        _document.lineLength(0) >= 3 &&
        _document.codeUnitAt(0, 0) == 0x23 &&
        _document.codeUnitAt(0, 1) == 0x21;
    final next = resolveGlazeLanguage(
      language: language,
      path: path,
      fence: fence,
      firstLine: firstLine ?? (hasShebang ? _document.line(0) : null),
      registry: _registry,
    );
    if (identical(next, _language)) {
      return;
    }
    final checkpointInterval = _highlighter.checkpointInterval;
    final cachedLines = _highlighter.cachedLines;
    _highlighter.dispose();
    _language = next;
    _highlighter = Highlighter(
      _language,
      _document,
      registry: _registry,
      checkpointInterval: checkpointInterval,
      cachedLines: cachedLines,
    );
    _version++;
    notifyListeners();
  }

  @override
  void dispose() {
    if (!_disposed) {
      _disposed = true;
      _highlighter.dispose();
    }
    super.dispose();
  }

  static bool _matchesPrefix(String prefix, String full) {
    final len = prefix.length;
    if (full.length < len) {
      return false;
    }
    for (var i = 0; i < len; i++) {
      if (prefix.codeUnitAt(i) != full.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }
}
