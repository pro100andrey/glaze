/// Justfile command runner language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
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
  editing: backtickHashEditing,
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
        s.scanUntil3(chDoubleQuote, chQuote, chColon) == s.length) {
      return StateId.root;
    }
    return lexLine(s, state);
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final mode = s.states[state]?.mode ?? 0;
    if (mode == _tripleDouble || mode == _tripleSingle) {
      final quote = mode == _tripleDouble ? chDoubleQuote : chQuote;
      return _closeTriple(s, quote) ? _topLevel(s) : state;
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
    if (s.unitAt(lead) == chHash) {
      s.emitRest(TokenKind.comment);
      return StateId.root;
    }
    if (s.unitAt(lead) == chOpenBracket) {
      final close = s.indexOfChar(chCloseBracket, lead + 1);
      if (close >= 0) {
        s
          ..emit(TokenKind.plain, lead)
          ..emit(TokenKind.annotation, close + 1);
      }
    }
    return _topLevel(s);
  }

  static int _tripleMode(int quote) =>
      quote == chDoubleQuote ? _tripleDouble : _tripleSingle;

  /// Emits a triple-quoted body, returning whether it closed on this line.
  static bool _closeTriple(TokenScanner s, int quote) {
    final close = s.indexOf(quote == chDoubleQuote ? '"""' : "'''");
    if (close < 0) {
      s.emitRest(TokenKind.string);
      return false;
    }
    s.emit(TokenKind.string, close + 3);
    return true;
  }

  void _recipeLine(TokenScanner s) {
    s.emit(TokenKind.plain, s.skipBlanks());
    if (s.atEnd) {
      return;
    }
    if (s.current == chHash && s.peek(1) == chBang) {
      s.emitRest(TokenKind.comment);
      return;
    }
    if (s.current == chAt || s.current == chMinus) {
      s.emitLength(TokenKind.operator, 1);
    }
    while (!s.atEnd) {
      final c = s.current;
      if (c == chOpenBrace && s.peek(1) == chOpenBrace) {
        final close = s.indexFrom('}}', s.pos + 2);
        s.emit(
          TokenKind.interpolation,
          close < 0 ? s.length : close + 2,
        );
      } else if (c == chDollar && isIdentStartUnit(s.peek(1))) {
        s.emit(TokenKind.variable, s.scanIdentifier(s.pos + 1));
      } else if (c == chDoubleQuote || c == chQuote || c == chBacktick) {
        _shortString(s, c);
      } else if (c == chHash && s.pos > 0 && isBlankUnit(s.peek(-1))) {
        s.emitRest(TokenKind.comment);
      } else {
        s.emit(
          TokenKind.plain,
          s.scanUntil4(
            chOpenBrace,
            chDollar,
            chDoubleQuote,
            chQuote,
            s.pos + 1,
          ),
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
      } else if (c == chHash) {
        s.emitRest(TokenKind.comment);
      } else if (c == chOpenBrace && s.peek(1) == chOpenBrace) {
        final close = s.indexFrom('}}', s.pos + 2);
        s.emit(
          TokenKind.interpolation,
          close < 0 ? len : close + 2,
        );
      } else if (c == chDoubleQuote || c == chQuote) {
        if (s.peek(1) == c && s.peek(2) == c) {
          s.emitLength(TokenKind.string, 3);
          if (!_closeTriple(s, c)) {
            return s.states.state(_tripleMode(c));
          }
        } else {
          _shortString(s, c);
        }
        firstWord = false;
      } else if (c == chBacktick) {
        _shortString(s, c);
        firstWord = false;
      } else if (c == chColon) {
        if (s.peek(1) == chEquals) {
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
            s.unitAt(after) == chColon &&
            s.unitAt(after + 1) == chEquals) {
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
      final stop = quote == chQuote
          ? s.indexOfChar(chQuote)
          : s.scanUntil2(quote, chBackslash);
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
      if (isIdentPartUnit(u) || u == chMinus) {
        i++;
      } else {
        break;
      }
    }
    return i;
  }
}
