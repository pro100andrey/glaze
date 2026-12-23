/// Go language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Go: keywords, built-in types, constants, calls, `//go:` compiler directives
/// as [TokenKind.annotation], block comments, runes, interpreted strings, and
/// multiline backtick raw strings.
const goLanguage = Language(
  name: 'go',
  aliases: ['golang'],
  extensions: ['go'],
  editing: backtickCEditing,
  lexer: _GoLexer(),
);

const _inComment = 1;
const _inRaw = 2;

const _kwBit = 1;
const _constBit = 2;
const _typeBit = 4;

final _words = WordTable.combine([
  (
    'break case chan const continue default defer else fallthrough for func '
            'go goto if import interface map package range return select '
            'struct switch type var'
        .split(' '),
    _kwBit,
  ),
  (const ['true', 'false', 'nil', 'iota'], _constBit),
  (
    'any bool byte comparable complex64 complex128 error float32 float64 int '
            'int8 int16 int32 int64 rune string uint uint8 uint16 uint32 '
            'uint64 uintptr'
        .split(' '),
    _typeBit,
  ),
]);

final class _GoLexer extends Lexer {
  const _GoLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _lex(s, state, skip: false);

  @override
  StateId skipLine(TokenScanner s, StateId state) {
    if (state.isRoot &&
        !s.isBalancedGuest &&
        s.scanUntil2(chBacktick, chSlash, 0) == s.length) {
      return StateId.root;
    }
    return _lex(s, state, skip: true);
  }

  StateId _lex(TokenScanner s, StateId state, {required bool skip}) {
    final mode = s.states[state]?.mode;
    if (mode == _inComment && !_closeComment(s)) {
      return state;
    }
    if (mode == _inRaw && !_closeRaw(s)) {
      return state;
    }
    TokenKind? declared;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
        continue;
      }
      final declares = declared;
      declared = null;
      if (c == chSlash && next == chSlash) {
        final isDirective = s.startsWith('//go:');
        s.emitRest(isDirective ? TokenKind.annotation : TokenKind.comment);
      } else if (c == chSlash && next == chStar) {
        s.emitLength(TokenKind.comment, 2);
        if (!_closeComment(s)) {
          return s.states.state(_inComment);
        }
      } else if (c == chBacktick) {
        s.emitLength(TokenKind.string, 1);
        if (!_closeRaw(s)) {
          return s.states.state(_inRaw);
        }
      } else if (c == chDoubleQuote) {
        _string(s);
      } else if (c == chQuote) {
        _rune(s);
      } else if (isDigitUnit(c) || c == chDot && isDigitUnit(next)) {
        s.emit(TokenKind.number, s.numberEnd());
      } else if (isIdentStartUnit(c)) {
        if (skip) {
          s.emit(TokenKind.plain, s.scanIdentifier());
        } else {
          declared = _name(s, declares);
        }
      } else if (c == chColon && next == chEquals) {
        s.emitLength(TokenKind.operator, 2);
      } else if (c < 128 && (asciiFlags[c] & charCOp) != 0 && c != chQuestion) {
        s.emitLength(TokenKind.operator, 1);
      } else if (c < 128 &&
          ((asciiFlags[c] & charCPunct) != 0 ||
              c == chOpenBrace ||
              c == chCloseBrace)) {
        s.emitLength(TokenKind.punctuation, 1);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return StateId.root;
  }

  TokenKind? _name(TokenScanner s, TokenKind? declares) {
    final start = s.pos;
    final end = s.scanWord();
    final after = end < s.length ? s.unitAt(end) : -1;
    final call =
        after == chOpenParen ||
        after == chOpenBracket && _hasGenericBracketCall(s, end);
    final member = s.peek(-1) == chDot;
    final tag = s.lookupLastWord(_words, start, end);
    final TokenKind kind;
    if (member) {
      kind = call ? TokenKind.function : TokenKind.plain;
    } else if ((tag & _kwBit) != 0) {
      kind = TokenKind.keyword;
    } else if (declares != null) {
      kind = declares;
    } else if ((tag & _constBit) != 0) {
      kind = TokenKind.constant;
    } else if ((tag & _typeBit) != 0) {
      kind = TokenKind.type;
    } else if (call) {
      kind = TokenKind.function;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    if (member) {
      return null;
    }
    if (s.isWord(start, end, 'type')) {
      return TokenKind.type;
    }
    if (s.isWord(start, end, 'func')) {
      return TokenKind.function;
    }
    return null;
  }
}

bool _closeComment(TokenScanner s) {
  final close = s.indexOf('*/');
  s.emit(TokenKind.comment, close < 0 ? s.length : close + 2);
  return close >= 0;
}

bool _closeRaw(TokenScanner s) {
  final close = s.indexOfChar(chBacktick);
  s.emit(TokenKind.string, close < 0 ? s.length : close + 1);
  return close >= 0;
}

void _string(TokenScanner s) {
  s.emitLength(TokenKind.string, 1);
  while (!s.atEnd) {
    s.emit(TokenKind.string, s.scanUntil2(chDoubleQuote, chBackslash));
    if (s.current == chDoubleQuote) {
      s.emitLength(TokenKind.string, 1);
      return;
    }
    if (!s.atEnd) {
      s.emit(TokenKind.escape, _escapeEnd(s));
    }
  }
}

void _rune(TokenScanner s) {
  final start = s.pos;
  int end;
  if (s.peek(1) == chBackslash) {
    s.emitLength(TokenKind.string, 1);
    end = _escapeEnd(s);
  } else {
    end = start + 1 + _characterLength(s, start + 1);
  }
  if (end < s.length && s.unitAt(end) == chQuote) {
    if (s.pos > start) {
      s
        ..emit(TokenKind.escape, end)
        ..emitLength(TokenKind.string, 1);
    } else {
      s.emit(TokenKind.string, end + 1);
    }
  } else if (s.pos == start) {
    s.emitLength(TokenKind.plain, 1);
  }
}

int _characterLength(TokenScanner s, int i) {
  if (i >= s.length || s.unitAt(i) == chQuote) {
    return 0;
  }
  final unit = s.unitAt(i);
  return unit >= 0xD800 && unit < 0xDC00 && i + 1 < s.length ? 2 : 1;
}

int _escapeEnd(TokenScanner s) {
  final start = s.pos + 1;
  return switch (s.peek(1)) {
    -1 => start,
    0x78 => _digitsUpTo(s, start + 1, 2, charHex), // x
    0x75 => _digitsUpTo(s, start + 1, 4, charHex), // u
    0x55 => _digitsUpTo(s, start + 1, 8, charHex), // U
    >= 0x30 && <= 0x37 => _digitsUpTo(s, start, 3, charOctal),
    _ => s.characterEnd(start),
  };
}

int _digitsUpTo(TokenScanner s, int from, int count, int mask) {
  final end = s.scanFlags(mask, from);
  return end - from > count ? from + count : end;
}

bool _hasGenericBracketCall(TokenScanner s, int open) {
  var depth = 0;
  final len = s.length;
  final limit = open + _lookahead < len ? open + _lookahead : len;
  for (var i = open; i < limit; i++) {
    final u = s.unitAt(i);
    if (u == chOpenBracket) {
      depth++;
    } else if (u == chCloseBracket) {
      if (--depth == 0) {
        final j = s.skipBlanks(i + 1);
        return j < len && s.unitAt(j) == chOpenParen;
      }
    } else if (u == 0x3B ||
        u == chOpenBrace ||
        u == chCloseBrace ||
        u == chDoubleQuote ||
        u == chQuote) {
      return false;
    }
  }
  return false;
}

const _lookahead = 128;
