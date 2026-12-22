/// Fast, zero-`RegExp` code-unit document search controller with zero-`String`
/// ASCII scanning and optional isolate offload.
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:glaze/glaze.dart';

import '../span/line_overlay.dart';
import '../theme/sub_themes.dart';

/// A single search hit in UTF-16 code units within a line.
final class GlazeSearchMatch {
  /// Creates a match on [line] covering `[start, end)`.
  const GlazeSearchMatch({
    required this.line,
    required this.start,
    required this.end,
  });

  /// Zero-based line index.
  final int line;

  /// Inclusive UTF-16 start offset within [line].
  final int start;

  /// Exclusive UTF-16 end offset within [line].
  final int end;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GlazeSearchMatch &&
          other.line == line &&
          other.start == start &&
          other.end == end;

  @override
  int get hashCode => Object.hash(line, start, end);
}

/// Result returned by batch or isolate search helpers.
final class GlazeSearchResult {
  /// Creates a search result holding ordered [matches].
  const GlazeSearchResult({
    required this.matches,
    required this.isTruncated,
  });

  /// Indexed matches in ascending document order.
  final List<GlazeSearchMatch> matches;

  /// Whether indexing stopped early at `maxMatches`.
  final bool isTruncated;
}

/// Pure-Dart search over a [Highlighted] snapshot, avoiding per-line `String`
/// allocations on ASCII lines. Safe to invoke inside `Isolate.run`.
GlazeSearchResult searchHighlightedSnapshot(
  Highlighted highlighted,
  String query, {
  bool caseSensitive = false,
  int maxMatches = GlazeSearchController.defaultMaxMatches,
}) => _searchLines(
  lineCount: highlighted.lineCount,
  lineLength: highlighted.lineLength,
  isAsciiLine: highlighted.isAsciiLine,
  codeUnitAt: highlighted.codeUnitAt,
  indexOfAny: highlighted.indexOfAny,
  lineText: highlighted.lineText,
  query: query,
  caseSensitive: caseSensitive,
  maxMatches: maxMatches,
);

/// Indexes text matches across a [Highlighter], [Highlighted], or [LineSource]
/// without regular expressions and produces line-scoped [GlazeLineOverlay]s in
/// logarithmic time.
final class GlazeSearchController extends ChangeNotifier {
  /// Creates a search controller capped at [maxMatches] hits.
  GlazeSearchController({this.maxMatches = defaultMaxMatches});

  /// Default upper bound on indexed matches to prevent UI stalls on 1-char
  /// queries over huge files.
  static const defaultMaxMatches = 10000;

  /// Maximum number of matches retained by a single search pass.
  final int maxMatches;

  var _query = '';
  var _caseSensitive = false;
  var _matches = const <GlazeSearchMatch>[];
  var _activeIndex = -1;
  var _truncated = false;
  var _searchGeneration = 0;
  var _disposed = false;
  var _revealGeneration = 0;
  Future<void>? _pending;
  var _pendingGeneration = -1;

  Highlighter? _highlighter;
  Highlighted? _highlighted;
  LineSource? _source;

  /// Current search query string.
  String get query => _query;

  /// Whether matching is case-sensitive.
  bool get caseSensitive => _caseSensitive;

  /// All indexed matches in ascending document order.
  List<GlazeSearchMatch> get matches => _matches;

  /// Active match index, or `-1` when there are no matches.
  int get activeIndex => _activeIndex;

  /// Currently selected match, or `null` when there are no matches.
  GlazeSearchMatch? get activeMatch =>
      _activeIndex >= 0 && _activeIndex < _matches.length
      ? _matches[_activeIndex]
      : null;

  /// Bumped by [next], [previous], and [selectMatch], so views can scroll to
  /// the active match again even when it did not change.
  int get revealGeneration => _revealGeneration;

  /// Whether indexing stopped early at [maxMatches].
  bool get isTruncated => _truncated;

  /// Attaches a [Highlighter] as the search source and re-runs the query.
  void attachHighlighter(Highlighter? highlighter) {
    _searchGeneration++;
    _highlighter = highlighter;
    _highlighted = null;
    _source = null;
    _reindex();
  }

  /// Attaches a [Highlighted] snapshot as the search source and re-runs.
  void attachHighlighted(Highlighted? highlighted) {
    _searchGeneration++;
    _highlighter = null;
    _highlighted = highlighted;
    _source = null;
    _reindex();
  }

  /// Attaches a [LineSource] as the search source and re-runs the query.
  void attachSource(LineSource? source) {
    _searchGeneration++;
    _highlighter = null;
    _highlighted = null;
    _source = source;
    _reindex();
  }

  /// Updates the search query and optional [caseSensitive] flag synchronously.
  void setQuery(String query, {bool? caseSensitive}) {
    final nextCase = caseSensitive ?? _caseSensitive;
    if (query == _query && nextCase == _caseSensitive && !_isPending) {
      return;
    }
    _searchGeneration++;
    _query = query;
    _caseSensitive = nextCase;
    _reindex();
  }

  bool get _isPending =>
      _pending != null && _pendingGeneration == _searchGeneration;

  /// Updates the search query, offloading [Highlighted] snapshots with at least
  /// [isolateLineThreshold] lines to `Isolate.run` and discarding stale results
  /// if another query or attachment arrives before completion.
  ///
  /// Repeating the query of a pending search returns that search's future. The
  /// web has no isolates, so there the search always runs synchronously.
  Future<void> setQueryAsync(
    String query, {
    bool? caseSensitive,
    int isolateLineThreshold = 20000,
  }) {
    final nextCase = caseSensitive ?? _caseSensitive;
    if (query == _query && nextCase == _caseSensitive) {
      return _isPending ? _pending! : Future.value();
    }
    _query = query;
    _caseSensitive = nextCase;
    final generation = ++_searchGeneration;
    final snap = _highlighted;
    if (query.isEmpty || _lineCount == 0) {
      _matches = const [];
      _activeIndex = -1;
      _truncated = false;
      notifyListeners();
      return Future.value();
    }
    if (!kIsWeb && snap != null && snap.lineCount >= isolateLineThreshold) {
      _pendingGeneration = generation;
      return _pending = _searchInIsolate(
        _isolateSearch(snap, query, nextCase, maxMatches),
        generation,
      );
    }
    _reindex();
    return Future.value();
  }

  // Static, so the closure sent to the isolate cannot capture the controller.
  static Future<GlazeSearchResult> _isolateSearch(
    Highlighted snap,
    String query,
    bool caseSensitive,
    int maxMatches,
  ) => Isolate.run(
    () => searchHighlightedSnapshot(
      snap,
      query,
      caseSensitive: caseSensitive,
      maxMatches: maxMatches,
    ),
  );

  Future<void> _searchInIsolate(
    Future<GlazeSearchResult> search,
    int generation,
  ) async {
    try {
      final result = await search;
      if (!_disposed && generation == _searchGeneration) {
        _pending = null;
        _applyResult(result, preserveActive: false, prevMatch: null);
      }
    } finally {
      if (generation == _pendingGeneration) {
        _pending = null;
      }
    }
  }

  /// Clears the current query and match list.
  void clear() => setQuery('');

  /// Re-scans the attached source (for example after edits or streaming).
  void refresh() {
    _searchGeneration++;
    _reindex(preserveActive: true);
  }

  /// Moves [activeIndex] forward, wrapping around to `0`.
  GlazeSearchMatch? next() {
    if (_matches.isEmpty) {
      return null;
    }
    _activeIndex = (_activeIndex + 1) % _matches.length;
    _revealGeneration++;
    notifyListeners();
    return _matches[_activeIndex];
  }

  /// Moves [activeIndex] backward, wrapping around to the last match.
  GlazeSearchMatch? previous() {
    if (_matches.isEmpty) {
      return null;
    }
    _activeIndex = (_activeIndex - 1 + _matches.length) % _matches.length;
    _revealGeneration++;
    notifyListeners();
    return _matches[_activeIndex];
  }

  /// Jumps directly to match [index] if in range.
  ///
  /// Selecting the active match again makes views scroll back to it.
  void selectMatch(int index) {
    if (_matches.isEmpty || index < 0 || index >= _matches.length) {
      return;
    }
    _activeIndex = index;
    _revealGeneration++;
    notifyListeners();
  }

  /// Returns [GlazeLineOverlay] entries for [line] in O(log M), returning
  /// `const []` when no matches fall on [line].
  List<GlazeLineOverlay> overlaysForLine(int line, GlazeOverlayTheme theme) {
    final list = _matches;
    final total = list.length;
    if (total == 0) {
      return const [];
    }
    var low = 0;
    var high = total;
    while (low < high) {
      final mid = (low + high) >>> 1;
      if (list[mid].line < line) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    if (low >= total || list[low].line != line) {
      return const [];
    }
    final out = <GlazeLineOverlay>[];
    for (var i = low; i < total && list[i].line == line; i++) {
      final match = list[i];
      final isActive = i == _activeIndex;
      out.add(
        GlazeLineOverlay(
          start: match.start,
          end: match.end,
          style: isActive
              ? theme.activeSearchMatchStyle
              : theme.searchMatchStyle,
          priority: isActive
              ? GlazeOverlayPriority.activeSearchMatch
              : GlazeOverlayPriority.searchMatch,
        ),
      );
    }
    return out;
  }

  void _reindex({bool preserveActive = false}) {
    final prevMatch = preserveActive ? activeMatch : null;
    final q = _query;
    final lineCount = _lineCount;
    if (q.isEmpty || lineCount == 0) {
      _matches = const [];
      _activeIndex = -1;
      _truncated = false;
      notifyListeners();
      return;
    }
    final result = _searchLines(
      lineCount: lineCount,
      lineLength: _lineLength,
      isAsciiLine: _isAsciiLine,
      codeUnitAt: _codeUnitAt,
      indexOfAny: _indexOfAny,
      lineText: _lineText,
      query: q,
      caseSensitive: _caseSensitive,
      maxMatches: maxMatches,
    );
    _applyResult(result, preserveActive: preserveActive, prevMatch: prevMatch);
  }

  void _applyResult(
    GlazeSearchResult result, {
    required bool preserveActive,
    required GlazeSearchMatch? prevMatch,
  }) {
    final found = result.matches;
    _matches = found;
    _truncated = result.isTruncated;
    if (found.isEmpty) {
      _activeIndex = -1;
    } else if (preserveActive && prevMatch != null) {
      var low = 0;
      var high = found.length;
      while (low < high) {
        final mid = (low + high) >>> 1;
        final m = found[mid];
        if (m.line < prevMatch.line ||
            (m.line == prevMatch.line && m.start < prevMatch.start)) {
          low = mid + 1;
        } else {
          high = mid;
        }
      }
      _activeIndex = low < found.length ? low : found.length - 1;
    } else {
      _activeIndex = 0;
    }
    notifyListeners();
  }

  int get _lineCount {
    final highlighter = _highlighter;
    if (highlighter != null) {
      return highlighter.lineCount;
    }
    final highlighted = _highlighted;
    if (highlighted != null) {
      return highlighted.lineCount;
    }
    final source = _source;
    if (source != null) {
      return source.lineCount;
    }
    return 0;
  }

  int _lineLength(int line) {
    final highlighter = _highlighter;
    if (highlighter != null) {
      return highlighter.lineLength(line);
    }
    final highlighted = _highlighted;
    if (highlighted != null) {
      return highlighted.lineLength(line);
    }
    return _source!.lineLength(line);
  }

  bool _isAsciiLine(int line) {
    final highlighter = _highlighter;
    if (highlighter != null) {
      return highlighter.isAsciiLine(line);
    }
    final highlighted = _highlighted;
    if (highlighted != null) {
      return highlighted.isAsciiLine(line);
    }
    return _source!.isAsciiLine(line);
  }

  int _codeUnitAt(int line, int column) {
    final highlighter = _highlighter;
    if (highlighter != null) {
      return highlighter.codeUnitAt(line, column);
    }
    final highlighted = _highlighted;
    if (highlighted != null) {
      return highlighted.codeUnitAt(line, column);
    }
    return _source!.codeUnitAt(line, column);
  }

  int _indexOfAny(int line, Uint8List table, int from) {
    final highlighter = _highlighter;
    if (highlighter != null) {
      return highlighter.indexOfAny(line, table, from);
    }
    final highlighted = _highlighted;
    if (highlighted != null) {
      return highlighted.indexOfAny(line, table, from);
    }
    final source = _source!;
    if (source is SourceDocument) {
      return source.indexOfAny(line, table, from);
    }
    if (source is EditableSourceDocument) {
      return source.indexOfAny(line, table, from);
    }
    final length = source.lineLength(line);
    for (var i = from; i < length; i++) {
      final unit = source.codeUnitAt(line, i);
      if (unit < table.length && table[unit] != 0) {
        return i;
      }
    }
    return -1;
  }

  String _lineText(int line) {
    final highlighter = _highlighter;
    if (highlighter != null) {
      return highlighter.line(line);
    }
    final highlighted = _highlighted;
    if (highlighted != null) {
      return highlighted.lineText(line);
    }
    return _source!.readLine(line);
  }

  @override
  void dispose() {
    _disposed = true;
    _searchGeneration++;
    super.dispose();
  }
}

GlazeSearchResult _searchLines({
  required int lineCount,
  required int Function(int line) lineLength,
  required bool Function(int line) isAsciiLine,
  required int Function(int line, int column) codeUnitAt,
  required int Function(int line, Uint8List table, int from) indexOfAny,
  required String Function(int line) lineText,
  required String query,
  required bool caseSensitive,
  required int maxMatches,
}) {
  if (query.isEmpty || lineCount == 0) {
    return const GlazeSearchResult(matches: [], isTruncated: false);
  }
  final needle = caseSensitive ? query : query.toLowerCase();
  final needleLen = needle.length;
  final queryIsAscii = _isPureAscii(query);
  final asciiNeedle = !caseSensitive && _isPureAscii(needle);
  final found = <GlazeSearchMatch>[];
  var truncated = false;
  // Units an ASCII match can start with.
  final firstUnits = Uint8List(128);
  if (queryIsAscii) {
    final first = needle.codeUnitAt(0);
    firstUnits[first] = 1;
    if (!caseSensitive && first >= 0x61 && first <= 0x7A) {
      firstUnits[first & ~0x20] = 1;
    }
  }

  outer:
  for (var line = 0; line < lineCount; line++) {
    if (queryIsAscii && isAsciiLine(line)) {
      final lineLen = lineLength(line);
      if (lineLen < needleLen) {
        continue;
      }
      final limit = lineLen - needleLen;
      var i = indexOfAny(line, firstUnits, 0);
      while (i >= 0 && i <= limit) {
        var matched = true;
        for (var j = 1; j < needleLen; j++) {
          final unit = codeUnitAt(line, i + j);
          final wanted = needle.codeUnitAt(j);
          if (unit != wanted &&
              (caseSensitive ||
                  unit < 0x41 ||
                  unit > 0x5A ||
                  (unit | 0x20) != wanted)) {
            matched = false;
            break;
          }
        }
        if (matched) {
          if (found.length >= maxMatches) {
            truncated = true;
            break outer;
          }
          found.add(GlazeSearchMatch(line: line, start: i, end: i + needleLen));
        }
        final next = i + (matched ? needleLen : 1);
        i = next > limit ? -1 : indexOfAny(line, firstUnits, next);
      }
      continue;
    }
    if (!queryIsAscii && (caseSensitive || !asciiNeedle) && isAsciiLine(line)) {
      continue;
    }

    final text = lineText(line);
    var from = 0;
    if (caseSensitive) {
      if (text.length < needleLen) {
        continue;
      }
      while (true) {
        final hit = text.indexOf(needle, from);
        if (hit < 0) {
          break;
        }
        if (found.length >= maxMatches) {
          truncated = true;
          break outer;
        }
        found.add(
          GlazeSearchMatch(line: line, start: hit, end: hit + needleLen),
        );
        from = hit + needleLen;
      }
    } else if (queryIsAscii && _isPureAscii(text)) {
      if (text.length < needleLen) {
        continue;
      }
      final limit = text.length - needleLen;
      for (var i = 0; i <= limit; i++) {
        if (_matchesAsciiFoldedAt(text, i, needle)) {
          if (found.length >= maxMatches) {
            truncated = true;
            break outer;
          }
          found.add(
            GlazeSearchMatch(line: line, start: i, end: i + needleLen),
          );
          i += needleLen - 1;
        }
      }
    } else {
      if (!asciiNeedle && _isPureAscii(text)) {
        continue;
      }
      final folded = text.toLowerCase();
      if (folded.length < needleLen) {
        continue;
      }
      if (folded.length == text.length) {
        while (true) {
          final hit = folded.indexOf(needle, from);
          if (hit < 0) {
            break;
          }
          if (_isSurrogateSplit(text, hit) ||
              _isSurrogateSplit(text, hit + needleLen)) {
            from = hit + 1;
            continue;
          }
          if (found.length >= maxMatches) {
            truncated = true;
            break outer;
          }
          found.add(
            GlazeSearchMatch(line: line, start: hit, end: hit + needleLen),
          );
          from = hit + needleLen;
        }
      } else {
        var pos = 0;
        while (pos < text.length) {
          final end = _matchUnicodeExpandingAt(text, pos, needle);
          if (end >= 0) {
            if (found.length >= maxMatches) {
              truncated = true;
              break outer;
            }
            found.add(GlazeSearchMatch(line: line, start: pos, end: end));
            pos = end;
          } else {
            pos += _codePointWidth(text, pos);
          }
        }
      }
    }
  }

  return GlazeSearchResult(matches: found, isTruncated: truncated);
}

bool _isPureAscii(String text) {
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) >= 0x80) {
      return false;
    }
  }
  return true;
}

bool _isSurrogateSplit(String text, int index) =>
    index > 0 &&
    index < text.length &&
    (text.codeUnitAt(index - 1) & 0xFC00) == 0xD800 &&
    (text.codeUnitAt(index) & 0xFC00) == 0xDC00;

int _codePointWidth(String text, int index) {
  if (index + 1 < text.length &&
      (text.codeUnitAt(index) & 0xFC00) == 0xD800 &&
      (text.codeUnitAt(index + 1) & 0xFC00) == 0xDC00) {
    return 2;
  }
  return 1;
}

bool _matchesAsciiFoldedAt(
  String haystack,
  int offset,
  String lowerAsciiQuery,
) {
  for (var j = 0; j < lowerAsciiQuery.length; j++) {
    final hc = haystack.codeUnitAt(offset + j);
    final qc = lowerAsciiQuery.codeUnitAt(j);
    if (hc == qc) {
      continue;
    }
    if (hc >= 0x41 && hc <= 0x5A && (hc | 0x20) == qc) {
      continue;
    }
    return false;
  }
  return true;
}

int _matchUnicodeExpandingAt(
  String text,
  int start,
  String lowerQuery,
) {
  final textLen = text.length;
  final qLen = lowerQuery.length;
  var ti = start;
  var qi = 0;
  while (qi < qLen) {
    if (ti >= textLen) {
      return -1;
    }
    final width = _codePointWidth(text, ti);
    final c0 = text.codeUnitAt(ti);
    final qc = lowerQuery.codeUnitAt(qi);
    if (width == 1 && c0 < 0x80) {
      final folded = (c0 >= 0x41 && c0 <= 0x5A) ? (c0 | 0x20) : c0;
      if (folded != qc) {
        return -1;
      }
      ti++;
      qi++;
      continue;
    }
    final folded = text.substring(ti, ti + width).toLowerCase();
    final fLen = folded.length;
    if (qi + fLen > qLen) {
      return -1;
    }
    for (var k = 0; k < fLen; k++) {
      if (folded.codeUnitAt(k) != lowerQuery.codeUnitAt(qi + k)) {
        return -1;
      }
    }
    ti += width;
    qi += fLen;
  }
  return ti;
}
