/// The search for the match of a bracket: [findGlazeBrackets].
///
/// The brackets are the pairs of [EditingData.brackets]. One in a string, an
/// escape, a comment, a doc comment or a regex does not count. The delimiters
/// of an interpolation and the code inside one do. Only brackets of one pair
/// are counted against each other.
library;

import 'dart:typed_data';

import 'package:glaze/glaze.dart';

/// How many lines a search for a bracket reads at most.
const glazeBracketSearchLines = 2000;

/// A place in a text: a line and a UTF-16 offset on it.
typedef GlazeBracketPosition = ({int line, int column});

/// The two brackets of a pair.
typedef GlazeBracketPair = ({
  GlazeBracketPosition open,
  GlazeBracketPosition close,
});

/// The pair of the bracket next to a caret at [column] of [line], or `null`.
///
/// The bracket before the caret is tried first, then the one after it, also
/// where the first has no match. Each search reads [maxLines] lines at most,
/// counting [line].
GlazeBracketPair? findGlazeBrackets(
  Highlighter highlighter,
  int line,
  int column, {
  int maxLines = glazeBracketSearchLines,
}) {
  for (var at = column - 1; at <= column; at++) {
    final match = matchGlazeBracket(
      highlighter,
      line,
      at,
      maxLines: maxLines,
    );
    if (match != null) {
      final bracket = (line: line, column: at);
      return match.line > line || match.line == line && match.column > at
          ? (open: bracket, close: match)
          : (open: match, close: bracket);
    }
  }
  return null;
}

/// Whether the unit at [column] of [line] is a bracket of the language that is
/// part of its code. Any [column] may be asked about.
bool isGlazeBracket(Highlighter highlighter, int line, int column) {
  if (column < 0 || column >= highlighter.lineLength(line)) {
    return false;
  }
  final unit = highlighter.codeUnitAt(line, column);
  final editing = highlighter.language.editing;
  return _indexOfBracket(editing.brackets, unit) >= 0 &&
      _isCode(highlighter, editing, highlighter.lineTokens(line), line, column);
}

/// The match of the bracket at [column] of [line], or `null` if that is no
/// bracket or its match is not within [maxLines] lines, counting [line].
///
/// Only a line that holds one of the two units of the pair is highlighted.
GlazeBracketPosition? matchGlazeBracket(
  Highlighter highlighter,
  int line,
  int column, {
  int maxLines = glazeBracketSearchLines,
}) {
  if (!isGlazeBracket(highlighter, line, column)) {
    return null;
  }
  final editing = highlighter.language.editing;
  final brackets = editing.brackets;
  final at = _indexOfBracket(brackets, highlighter.codeUnitAt(line, column));
  final forward = at.isEven;
  final open = brackets.codeUnitAt(forward ? at : at - 1);
  final close = brackets.codeUnitAt(forward ? at + 1 : at);
  if (open == close) {
    return null;
  }
  final table = Uint8List((open > close ? open : close) + 1);
  table[open] = 1;
  table[close] = 1;
  return forward
      ? _forward(highlighter, editing, table, open, line, column, maxLines)
      : _backward(highlighter, editing, table, open, line, column, maxLines);
}

GlazeBracketPosition? _forward(
  Highlighter highlighter,
  EditingData editing,
  Uint8List table,
  int open,
  int line,
  int column,
  int maxLines,
) {
  final count = highlighter.lineCount;
  final end = count - line > maxLines ? line + maxLines : count;
  // Brackets opened after the one asked about, and not closed yet.
  var depth = 0;
  var from = column + 1;
  for (var i = line; i < end; i++) {
    var at = from < highlighter.lineLength(i)
        ? highlighter.indexOfAny(i, table, from)
        : -1;
    from = 0;
    if (at < 0) {
      continue;
    }
    final tokens = highlighter.lineTokens(i);
    while (at >= 0) {
      if (_isCode(highlighter, editing, tokens, i, at)) {
        if (highlighter.codeUnitAt(i, at) == open) {
          depth++;
        } else if (depth == 0) {
          return (line: i, column: at);
        } else {
          depth--;
        }
      }
      at = highlighter.indexOfAny(i, table, at + 1);
    }
  }
  return null;
}

GlazeBracketPosition? _backward(
  Highlighter highlighter,
  EditingData editing,
  Uint8List table,
  int open,
  int line,
  int column,
  int maxLines,
) {
  final end = line >= maxLines ? line - maxLines : -1;
  // Brackets closed before the one asked about, and not opened yet.
  var depth = 0;
  for (var i = line; i > end; i--) {
    var at = highlighter.indexOfAny(i, table);
    final limit = i == line ? column : highlighter.lineLength(i);
    if (at < 0 || at >= limit) {
      continue;
    }
    final first = at;
    final tokens = highlighter.lineTokens(i);
    // Openings less closings: up to here, and the least before an opening.
    var balance = 0;
    var least = 0;
    var opens = false;
    while (at >= 0 && at < limit) {
      if (_isCode(highlighter, editing, tokens, i, at)) {
        if (highlighter.codeUnitAt(i, at) == open) {
          if (!opens || balance < least) {
            least = balance;
            opens = true;
          }
          balance++;
        } else {
          balance--;
        }
      }
      at = highlighter.indexOfAny(i, table, at + 1);
    }
    if (!opens || balance - least <= depth) {
      depth -= balance;
      continue;
    }
    // The match is on this line: the last opening after which the line has
    // `depth` more openings than closings.
    final after = balance - depth;
    var found = -1;
    var sum = 0;
    at = first;
    while (at >= 0 && at < limit) {
      if (_isCode(highlighter, editing, tokens, i, at)) {
        if (highlighter.codeUnitAt(i, at) == open) {
          if (++sum == after) {
            found = at;
          }
        } else {
          sum--;
        }
      }
      at = highlighter.indexOfAny(i, table, at + 1);
    }
    return (line: i, column: found);
  }
  return null;
}

/// The index of [unit] in [brackets], or `-1`.
int _indexOfBracket(String brackets, int unit) {
  for (var i = 0; i < brackets.length; i++) {
    if (brackets.codeUnitAt(i) == unit) {
      return i;
    }
  }
  return -1;
}

/// Whether the unit at [column] of [line], with [tokens], is part of the code.
bool _isCode(
  Highlighter highlighter,
  EditingData editing,
  LineTokens tokens,
  int line,
  int column,
) {
  final i = tokens.tokenAt(column);
  if (i >= tokens.count) {
    return true;
  }
  return switch (tokens.tokenKind(i)) {
    TokenKind.string ||
    TokenKind.escape ||
    TokenKind.comment ||
    TokenKind.docComment ||
    TokenKind.regex => false,
    TokenKind.plain ||
    TokenKind.punctuation ||
    TokenKind.operator ||
    TokenKind.interpolation => true,
    // A quoted key or name is a string under another kind.
    _ => !_isQuote(editing, highlighter.codeUnitAt(line, tokens.tokenStart(i))),
  };
}

bool _isQuote(EditingData editing, int unit) =>
    unit == 0x22 || unit == 0x27 || editing.isQuote(unit);
