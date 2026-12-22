/// Fast, zero-`RegExp` code-unit document search controller.
library;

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

  /// Whether indexing stopped early at [maxMatches].
  bool get isTruncated => _truncated;

  /// Attaches a [Highlighter] as the search source and re-runs the query.
  void attachHighlighter(Highlighter? highlighter) {
    _highlighter = highlighter;
    _highlighted = null;
    _source = null;
    _reindex();
  }

  /// Attaches a [Highlighted] snapshot as the search source and re-runs.
  void attachHighlighted(Highlighted? highlighted) {
    _highlighter = null;
    _highlighted = highlighted;
    _source = null;
    _reindex();
  }

  /// Attaches a [LineSource] as the search source and re-runs the query.
  void attachSource(LineSource? source) {
    _highlighter = null;
    _highlighted = null;
    _source = source;
    _reindex();
  }

  /// Updates the search query and optional [caseSensitive] flag.
  void setQuery(String query, {bool? caseSensitive}) {
    final nextCase = caseSensitive ?? _caseSensitive;
    if (query == _query && nextCase == _caseSensitive) {
      return;
    }
    _query = query;
    _caseSensitive = nextCase;
    _reindex();
  }

  /// Clears the current query and match list.
  void clear() => setQuery('');

  /// Re-scans the attached source (for example after edits or streaming).
  void refresh() => _reindex();

  /// Moves [activeIndex] forward, wrapping around to `0`.
  GlazeSearchMatch? next() {
    if (_matches.isEmpty) {
      return null;
    }
    _activeIndex = (_activeIndex + 1) % _matches.length;
    notifyListeners();
    return _matches[_activeIndex];
  }

  /// Moves [activeIndex] backward, wrapping around to the last match.
  GlazeSearchMatch? previous() {
    if (_matches.isEmpty) {
      return null;
    }
    _activeIndex = (_activeIndex - 1 + _matches.length) % _matches.length;
    notifyListeners();
    return _matches[_activeIndex];
  }

  /// Jumps directly to match [index] if in range.
  void selectMatch(int index) {
    if (_matches.isEmpty || index < 0 || index >= _matches.length) {
      return;
    }
    if (_activeIndex == index) {
      return;
    }
    _activeIndex = index;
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
    // Lower bound binary search for the first match with match.line >= line.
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

  void _reindex() {
    final q = _query;
    final lineCount = _lineCount;
    if (q.isEmpty || lineCount == 0) {
      _matches = const [];
      _activeIndex = -1;
      _truncated = false;
      notifyListeners();
      return;
    }
    final needle = _caseSensitive ? q : q.toLowerCase();
    final needleLen = needle.length;
    final found = <GlazeSearchMatch>[];
    var truncated = false;

    outer:
    for (var line = 0; line < lineCount; line++) {
      final text = _lineText(line);
      if (text.length < needleLen) {
        continue;
      }
      var from = 0;
      if (_caseSensitive) {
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
      } else {
        final limit = text.length - needleLen;
        for (var i = 0; i <= limit; i++) {
          if (_matchesFoldedAt(text, i, needle)) {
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
      }
    }

    _matches = found;
    _truncated = truncated;
    _activeIndex = found.isEmpty ? -1 : 0;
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

  static bool _matchesFoldedAt(String haystack, int offset, String lowerQuery) {
    for (var j = 0; j < lowerQuery.length; j++) {
      final hc = haystack.codeUnitAt(offset + j);
      final qc = lowerQuery.codeUnitAt(j);
      if (hc == qc) {
        continue;
      }
      if (hc >= 0x41 && hc <= 0x5A && (hc + 32) == qc) {
        continue;
      }
      if (hc >= 0x80 &&
          String.fromCharCode(hc).toLowerCase() == String.fromCharCode(qc)) {
        continue;
      }
      return false;
    }
    return true;
  }
}
