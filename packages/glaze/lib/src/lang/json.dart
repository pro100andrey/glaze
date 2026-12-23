/// JSON, JSONC, JSON5, ARB, and JSON Lines language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// JSON (including JSONC, JSON5, ARB, JSONL/NDJSON, GeoJSON, and JSON
/// lockfiles): keys vs strings, escapes, hand-written numbers (no `RegExp`),
/// `true`/`false`/`null`, `//` comments, and multiline `/* */` comments.
const jsonLanguage = Language(
  name: 'json',
  aliases: ['jsonc', 'json5', 'arb', 'jsonl', 'ndjson'],
  extensions: ['json', 'jsonc', 'json5', 'arb', 'jsonl', 'ndjson', 'geojson'],
  fileNames: [
    '.babelrc', 'package-lock.json', 'flake.lock', 'composer.lock', //
    'deno.lock', 'bun.lock', 'pipfile.lock',
  ],
  editing: EditingData(
    quotes: '"',
  ),
  lexer: _JsonLexer(),
);

const _inComment = 1;

final _constants = WordSet.split('true false null');

final class _JsonLexer extends Lexer {
  const _JsonLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _lex(s, state, skip: false);

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot && !s.isBalancedGuest && s.indexOfChar(chSlash) < 0) {
      return StateId.root;
    }
    return _lex(s, state, skip: true);
  }

  StateId _lex(TokenScanner s, StateId state, {required bool skip}) {
    var inComment = !state.isRoot;
    while (!s.atEnd) {
      if (inComment) {
        final close = s.indexOf('*/');
        if (close < 0) {
          s.emitRest(TokenKind.comment);
          return s.states.state(_inComment);
        }
        s.emit(TokenKind.comment, close + 2);
        inComment = false;
        continue;
      }
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chDoubleQuote || c == chQuote) {
        if (skip) {
          s.emit(TokenKind.plain, _stringEnd(s));
        } else {
          _string(s);
        }
      } else if (_isPunctuation(c)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else if (c == chSlash && s.peek(1) == chSlash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chSlash && s.peek(1) == chStar) {
        s.emitLength(TokenKind.comment, 2);
        inComment = true;
      } else if (skip) {
        final next = s.scanUntil3(
          chDoubleQuote,
          chQuote,
          chSlash,
          s.pos + 1,
        );
        s.emit(TokenKind.plain, next);
      } else if (c == chMinus ||
          c == chPlus ||
          isDigitUnit(c) ||
          (c == chDot && isDigitUnit(s.peek(1)))) {
        final end = _jsonNumberEnd(s);
        if (end > s.pos) {
          s.emit(TokenKind.number, end);
        } else {
          s.emitLength(TokenKind.plain, 1);
        }
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = s.scanIdentifier();
        s.emit(
          s.hasWord(_constants, start, end)
              ? TokenKind.constant
              : TokenKind.plain,
          end,
        );
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return inComment ? s.states.state(_inComment) : StateId.root;
  }

  int _stringEnd(TokenScanner s) {
    final len = s.length;
    final quote = s.current;
    var end = s.pos + 1;
    while (end < len) {
      end = s.scanUntil2(quote, chBackslash, end);
      if (end >= len) {
        return len;
      }
      if (s.unitAt(end) == quote) {
        return end + 1;
      }
      end += 2;
    }
    return len;
  }

  void _string(TokenScanner s) {
    final len = s.length;
    final quote = s.current;
    final firstStop = s.scanUntil2(quote, chBackslash, s.pos + 1);
    if (firstStop < len && s.unitAt(firstStop) == quote) {
      final end = firstStop + 1;
      final after = s.skipBlanks(end);
      final kind = after < len && s.unitAt(after) == chColon
          ? TokenKind.key
          : TokenKind.string;
      s.emit(kind, end);
      return;
    }
    final end = _stringEnd(s);
    final after = s.skipBlanks(end);
    final kind = after < len && s.unitAt(after) == chColon
        ? TokenKind.key
        : TokenKind.string;
    while (s.pos < end) {
      var escape = s.pos;
      while (escape < end && s.unitAt(escape) != chBackslash) {
        escape++;
      }
      if (escape >= end) {
        s.emit(kind, end);
      } else {
        s.emit(kind, escape);
        final afterEsc =
            s.peek(1) == _u && escape + 6 <= end && _isHex4(s, escape + 2)
            ? escape + 6
            : s.characterEnd(escape + 1);
        s.emit(TokenKind.escape, afterEsc > end ? end : afterEsc);
      }
    }
  }
}

/// Hand-written JSON/JSON5 number matcher: returns exclusive end offset or
/// `s.pos` when no valid number starts at `s.pos`.
int _jsonNumberEnd(TokenScanner s) {
  final start = s.pos;
  final len = s.length;
  var i = start;
  if (i < len && (s.unitAt(i) == chMinus || s.unitAt(i) == chPlus)) {
    i++;
  }
  if (i >= len) {
    return start;
  }
  if (s.unitAt(i) == 0x30 && i + 1 < len && (s.unitAt(i + 1) | 0x20) == 0x78) {
    final hexEnd = s.scanFlags(charHex, i + 2);
    return hexEnd > i + 2 ? hexEnd : start;
  }
  final intEnd = s.scanFlags(charDigit, i);
  final hasIntDigits = intEnd > i;
  i = intEnd;
  var hasFracDigits = false;
  if (i < len && s.unitAt(i) == chDot) {
    if (i + 1 < len && isDigitUnit(s.unitAt(i + 1))) {
      i = s.scanFlags(charDigit, i + 1);
      hasFracDigits = true;
    } else if (hasIntDigits) {
      // Allow trailing dot in JSON5 (`1.`).
      i++;
    } else {
      return start;
    }
  }
  if (!hasIntDigits && !hasFracDigits) {
    return start;
  }
  if (i < len && (s.unitAt(i) | 0x20) == 0x65) {
    var j = i + 1;
    if (j < len && (s.unitAt(j) == chPlus || s.unitAt(j) == chMinus)) {
      j++;
    }
    if (j < len && isDigitUnit(s.unitAt(j))) {
      i = s.scanFlags(charDigit, j + 1);
    }
  }
  return i;
}

bool _isHex4(TokenScanner s, int from) =>
    isHexUnit(s.unitAt(from)) &&
    isHexUnit(s.unitAt(from + 1)) &&
    isHexUnit(s.unitAt(from + 2)) &&
    isHexUnit(s.unitAt(from + 3));

bool _isPunctuation(int unit) => switch (unit) {
  0x7B || 0x7D || 0x5B || 0x5D || 0x2C || 0x3A => true,
  _ => false,
};

const _u = 0x75;
