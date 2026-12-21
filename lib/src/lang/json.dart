/// JSON, JSONC, JSON5, ARB, and JSON Lines language definition and lexer.
library;

import '../kernel/char_table.dart';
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
  fileNames: ['.babelrc', 'flake.lock', 'composer.lock', 'package-lock.json'],
  lexer: _JsonLexer(),
);

const _inComment = 1;

final _constants = WordSet.split('true false null');

final class _JsonLexer extends Lexer {
  const _JsonLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _lex(s, state, skip: false);

  @override
  StateId skipLine(TokenScanner s, StateId state) => _lex(s, state, skip: true);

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
      } else if (c == _quote) {
        if (skip) {
          s.emit(TokenKind.plain, _stringEnd(s));
        } else {
          _string(s);
        }
      } else if (c == _slash && s.peek(1) == _slash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _slash && s.peek(1) == _star) {
        s.emitLength(TokenKind.comment, 2);
        inComment = true;
      } else if (skip) {
        final next = s.scanUntil2(_quote, _slash, s.pos + 1);
        s.emit(TokenKind.plain, next);
      } else if (c == _minus ||
          c == _plus ||
          isDigitUnit(c) ||
          (c == _dot && isDigitUnit(s.peek(1)))) {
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
      } else if (_isPunctuation(c)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return inComment ? s.states.state(_inComment) : StateId.root;
  }

  int _stringEnd(TokenScanner s) {
    final len = s.length;
    var end = s.pos + 1;
    while (end < len) {
      final c = s.unitAt(end);
      if (c == _quote) {
        return end + 1;
      }
      end += c == _backslash ? 2 : 1;
    }
    return len;
  }

  void _string(TokenScanner s) {
    final len = s.length;
    final firstStop = s.scanUntil2(_quote, _backslash, s.pos + 1);
    if (firstStop < len && s.unitAt(firstStop) == _quote) {
      final end = firstStop + 1;
      final after = s.skipBlanks(end);
      final kind = after < len && s.unitAt(after) == _colon
          ? TokenKind.key
          : TokenKind.string;
      s.emit(kind, end);
      return;
    }
    final end = _stringEnd(s);
    final after = s.skipBlanks(end);
    final kind = after < len && s.unitAt(after) == _colon
        ? TokenKind.key
        : TokenKind.string;
    while (s.pos < end) {
      var escape = s.pos;
      while (escape < end && s.unitAt(escape) != _backslash) {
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
  if (i < len && (s.unitAt(i) == _minus || s.unitAt(i) == _plus)) {
    i++;
  }
  if (i >= len) {
    return start;
  }
  if (s.unitAt(i) == 0x30 && i + 1 < len && (s.unitAt(i + 1) | 0x20) == 0x78) {
    final hexEnd = s.scanFlags(charHex, i + 2);
    return hexEnd > i + 2 ? hexEnd : start;
  }
  var hasIntDigits = false;
  while (i < len && isDigitUnit(s.unitAt(i))) {
    hasIntDigits = true;
    i++;
  }
  var hasFracDigits = false;
  if (i < len && s.unitAt(i) == _dot) {
    if (i + 1 < len && isDigitUnit(s.unitAt(i + 1))) {
      i++;
      while (i < len && isDigitUnit(s.unitAt(i))) {
        hasFracDigits = true;
        i++;
      }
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
    if (j < len && (s.unitAt(j) == _plus || s.unitAt(j) == _minus)) {
      j++;
    }
    if (j < len && isDigitUnit(s.unitAt(j))) {
      i = j + 1;
      while (i < len && isDigitUnit(s.unitAt(i))) {
        i++;
      }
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

const _quote = 0x22;
const _backslash = 0x5C;
const _slash = 0x2F;
const _star = 0x2A;
const _minus = 0x2D;
const _plus = 0x2B;
const _dot = 0x2E;
const _colon = 0x3A;
const _u = 0x75;
