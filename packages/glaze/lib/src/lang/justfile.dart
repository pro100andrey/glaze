/// Justfile command runner language definition and lexer.
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Justfile (`justfile`, `.justfile`, `*.just`): directives, attributes,
/// assignments, triple-quoted strings, recipe headers, indented recipe bodies
/// with `{{...}}` interpolation, and `#` comments.
const justLanguage = Language(
  name: 'just',
  aliases: ['justfile'],
  extensions: ['just'],
  fileNames: ['justfile', '.justfile'],
  interpreters: ['just'],
  lexer: _JustLexer(),
);

const _recipe = 1;
const _tripleDouble = 2;
const _tripleSingle = 3;

final _keywords = WordSet.split(
  'alias export if else import mod set shell unexport',
);

final class _JustLexer extends Lexer {
  const _JustLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil3(_doubleQuote, _quote, _colon) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final mode = s.states[state]?.mode ?? 0;
    if (mode == _tripleDouble || mode == _tripleSingle) {
      return _triple(s, mode == _tripleDouble ? _doubleQuote : _quote, mode);
    }
    if (s.atEnd) {
      return state;
    }
    final first = s.current;
    if (mode == _recipe && isBlankUnit(first)) {
      _recipeLine(s);
      return state;
    }
    final lead = s.skipBlanks(0);
    if (lead == s.length) {
      return mode == _recipe ? state : StateId.root;
    }
    if (s.unitAt(lead) == _hash) {
      s.emitRest(TokenKind.comment);
      return StateId.root;
    }
    if (s.unitAt(lead) == _openBracket) {
      final close = s.indexOfChar(_closeBracket, lead + 1);
      if (close >= 0) {
        s
          ..emit(TokenKind.plain, lead)
          ..emit(TokenKind.annotation, close + 1);
      }
    }
    return _topLevel(s);
  }

  StateId _triple(TokenScanner s, int quote, int mode) {
    final mark = quote == _doubleQuote ? '"""' : "'''";
    final close = s.indexOf(mark);
    if (close < 0) {
      s.emitRest(TokenKind.string);
      return s.states.state(mode);
    }
    s.emit(TokenKind.string, close + 3);
    return _topLevel(s);
  }

  void _recipeLine(TokenScanner s) {
    s.emit(TokenKind.plain, s.skipBlanks());
    if (s.atEnd) {
      return;
    }
    if (s.current == _hash && s.peek(1) == _bang) {
      s.emitRest(TokenKind.comment);
      return;
    }
    if (s.current == _at || s.current == _minus) {
      s.emitLength(TokenKind.operator, 1);
    }
    while (!s.atEnd) {
      final c = s.current;
      if (c == _openBrace && s.peek(1) == _openBrace) {
        final close = s.indexFrom('}}', s.pos + 2);
        s.emit(
          TokenKind.interpolation,
          close < 0 ? s.length : close + 2,
        );
      } else if (c == _dollar && isIdentStartUnit(s.peek(1))) {
        s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
      } else if (c == _doubleQuote || c == _quote || c == _backtick) {
        _shortString(s, c);
      } else if (c == _hash && s.pos > 0 && isBlankUnit(s.peek(-1))) {
        s.emitRest(TokenKind.comment);
      } else {
        s.emit(
          TokenKind.plain,
          s.scanUntil4(_openBrace, _dollar, _doubleQuote, _quote, s.pos + 1),
        );
      }
    }
  }

  StateId _topLevel(TokenScanner s) {
    final len = s.length;
    var sawColon = false;
    var isHeader = false;
    var firstWord = true;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == _hash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _openBrace && s.peek(1) == _openBrace) {
        final close = s.indexFrom('}}', s.pos + 2);
        s.emit(
          TokenKind.interpolation,
          close < 0 ? len : close + 2,
        );
      } else if (c == _doubleQuote || c == _quote) {
        if (s.peek(1) == c && s.peek(2) == c) {
          final mode = c == _doubleQuote ? _tripleDouble : _tripleSingle;
          s.emitLength(TokenKind.string, 3);
          return _triple(s, c, mode);
        }
        _shortString(s, c);
        firstWord = false;
      } else if (c == _backtick) {
        _shortString(s, c);
        firstWord = false;
      } else if (c == _colon) {
        if (s.peek(1) == _equals) {
          s.emitLength(TokenKind.operator, 2);
        } else {
          sawColon = true;
          isHeader = true;
          s.emitLength(TokenKind.punctuation, 1);
        }
        firstWord = false;
      } else if (isIdentStartUnit(c)) {
        final start = s.pos;
        final end = _scanRecipeName(s, start);
        final after = s.skipBlanks(end);
        if (firstWord && s.hasWord(_keywords, start, end)) {
          s.emit(TokenKind.keyword, end);
        } else if (firstWord &&
            after < len &&
            s.unitAt(after) == _colon &&
            s.unitAt(after + 1) == _equals) {
          s.emit(TokenKind.variable, end);
        } else if (firstWord && !sawColon) {
          s.emit(TokenKind.function, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
        firstWord = false;
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0) {
        s.emitLength(TokenKind.operator, 1);
      } else {
        s.emitLength(TokenKind.punctuation, 1);
      }
    }
    return isHeader ? s.states.state(_recipe) : StateId.root;
  }

  static void _shortString(TokenScanner s, int quote) {
    final len = s.length;
    s.emitLength(TokenKind.string, 1);
    while (!s.atEnd) {
      final stop = quote == _quote
          ? s.indexOfChar(_quote)
          : s.scanUntil2(quote, _backslash);
      s.emit(TokenKind.string, stop < 0 ? len : stop);
      if (s.atEnd) {
        return;
      }
      if (s.current == quote) {
        s.emitLength(TokenKind.string, 1);
        return;
      }
      final next = s.pos + 1;
      s.emit(TokenKind.escape, next < len ? s.characterEnd(next) : len);
    }
  }

  static int _scanRecipeName(TokenScanner s, int from) {
    final len = s.length;
    var i = from;
    while (i < len) {
      final u = s.unitAt(i);
      if (isIdentPartUnit(u) || u == _minus) {
        i++;
      } else {
        break;
      }
    }
    return i;
  }
}

const _hash = 0x23;
const _bang = 0x21;
const _at = 0x40;
const _minus = 0x2D;
const _dollar = 0x24;
const _doubleQuote = 0x22;
const _quote = 0x27;
const _backtick = 0x60;
const _backslash = 0x5C;
const _colon = 0x3A;
const _equals = 0x3D;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _openBrace = 0x7B;
