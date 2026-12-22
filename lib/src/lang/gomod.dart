/// Go module file definition and lexer (`go.mod`, `go.work`, `go.sum`,
/// `go.work.sum`).
library;

import '../kernel/char_table.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// `go.mod`, `go.work`, `go.sum`, and `go.work.sum`: directives, versions,
/// strings, `=>` replacements, parenthesized blocks, and `//` comments.
const gomodLanguage = Language(
  name: 'gomod',
  aliases: ['go.mod', 'go.work', 'go.sum', 'go.work.sum'],
  fileNames: ['go.mod', 'go.work', 'go.sum', 'go.work.sum'],
  lexer: _GomodLexer(),
);

const _block = 0;

final _directives = WordSet.split(
  'exclude go godebug ignore module replace require retract toolchain use',
);

final class _GomodLexer extends Lexer {
  const _GomodLexer();

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    var block = s.states[state]?.mode == _block;
    final len = s.length;
    var i = s.pos;
    while (i < len) {
      final c = s.unitAt(i);
      if (isBlankUnit(c) ||
          c == _comma ||
          c == _openBracket ||
          c == _closeBracket) {
        i++;
      } else if (c == _openParen) {
        block = true;
        i++;
      } else if (c == _closeParen) {
        block = false;
        i++;
      } else if (c == _slash && s.unitAt(i + 1) == _slash) {
        break;
      } else if (c == _doubleQuote || c == _backtick) {
        i++;
        while (i < len && s.unitAt(i) != c) {
          i += c == _doubleQuote && s.unitAt(i) == _backslash ? 2 : 1;
        }
        i++;
      } else if (c == _equals && s.unitAt(i + 1) == _greater) {
        i += 2;
      } else {
        i = _scanWordEnd(s, i);
      }
    }
    return block ? s.states.state(_block) : StateId.root;
  }

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var block = s.states[state]?.mode == _block;
    var first = true;
    while (!s.atEnd) {
      final c = s.current;
      if (isBlankUnit(c) ||
          c == _comma ||
          c == _openBracket ||
          c == _closeBracket) {
        s.emitLength(TokenKind.plain, 1);
      } else if (c == _openParen) {
        block = true;
        first = false;
        s.emitLength(TokenKind.plain, 1);
      } else if (c == _closeParen) {
        block = false;
        s.emitLength(TokenKind.plain, 1);
      } else if (c == _slash && s.peek(1) == _slash) {
        s.emitRest(TokenKind.comment);
      } else if (c == _doubleQuote || c == _backtick) {
        var i = s.pos + 1;
        final len = s.length;
        while (i < len && s.unitAt(i) != c) {
          i += c == _doubleQuote && s.unitAt(i) == _backslash ? 2 : 1;
        }
        s.emit(TokenKind.string, i < len ? i + 1 : len);
        first = false;
      } else if (c == _equals && s.peek(1) == _greater) {
        s.emitLength(TokenKind.punctuation, 2);
        first = false;
      } else {
        final start = s.pos;
        final end = _scanWordEnd(s, start);
        final length = end - start;
        if (first &&
            !block &&
            length <= 9 &&
            s.hasWord(_directives, start, end)) {
          s.emit(TokenKind.keyword, end);
        } else if (_isVersion(s, start, end)) {
          s.emit(TokenKind.number, end);
        } else {
          s.emit(TokenKind.plain, end);
        }
        first = false;
      }
    }
    return block ? s.states.state(_block) : StateId.root;
  }

  static int _scanWordEnd(TokenScanner s, int from) {
    var i = from;
    final len = s.length;
    while (i < len) {
      final c = s.unitAt(i);
      if (isBlankUnit(c) ||
          c == _openParen ||
          c == _closeParen ||
          c == _comma ||
          c == _doubleQuote ||
          c == _backtick ||
          c == _openBracket ||
          c == _closeBracket) {
        break;
      }
      i++;
    }
    return i;
  }

  static bool _isVersion(TokenScanner s, int from, int to) {
    final head = s.unitAt(from);
    final length = to - from;
    final second = from + 1 < to ? s.unitAt(from + 1) : -1;
    return isDigitUnit(head) ||
        head == _v && length > 1 && isDigitUnit(second) ||
        head == _g &&
            length > 2 &&
            second == _o &&
            isDigitUnit(s.unitAt(from + 2));
  }
}

const _slash = 0x2F;
const _openParen = 0x28;
const _closeParen = 0x29;
const _comma = 0x2C;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _equals = 0x3D;
const _greater = 0x3E;
const _doubleQuote = 0x22;
const _backtick = 0x60;
const _backslash = 0x5C;
const _v = 0x76;
const _g = 0x67;
const _o = 0x6F;
