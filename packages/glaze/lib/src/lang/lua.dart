/// Lua language definition and lexer.
library;

import '../kernel/ascii.dart';
import '../kernel/char_table.dart';
import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/scanner.dart';
import '../kernel/state_table.dart';
import '../kernel/token.dart';
import '../kernel/word_table.dart';

/// Lua: keywords, standard library globals, functions, `::labels::`, `---` doc
/// comments, hex/binary-exponent numbers, backslash-continued strings, and long
/// brackets (`--[[...]]`, `[=[...]=]`) matched without allocating delimiter
/// strings.
const luaLanguage = Language(
  name: 'lua',
  aliases: ['rockspec'],
  extensions: ['lua', 'rockspec'],
  editing: EditingData(
    lineComment: '--',
    blockComment: (open: '--[[', close: ']]'),
    quotes: '"\'',
  ),
  lexer: _LuaLexer(),
);

const _longString = 1; // flags: `=` count
const _longComment = 2; // flags: `=` count
const _quoted = 3; // flags: quote code unit

const _kwBit = 1;
const _constBit = 2;
const _builtinBit = 4;

final _words = WordTable.combine([
  (
    'and break do else elseif end for function goto if in local not or repeat '
            'return then until while'
        .split(' '),
    _kwBit,
  ),
  (const ['nil', 'true', 'false', 'self'], _constBit),
  (
    'assert collectgarbage dofile error getmetatable ipairs load loadfile next '
            'pairs pcall print rawequal rawget rawlen rawset require select '
            'setmetatable tonumber tostring type xpcall unpack string table '
            'math io os coroutine debug utf8 package _G _ENV _VERSION'
        .split(' '),
    _builtinBit,
  ),
]);

final class _LuaLexer extends Lexer {
  const _LuaLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) => _lex(s, state, skip: false);

  @override
  StateId skipLine(TokenScanner s, StateId state) => _lex(s, state, skip: true);

  StateId _lex(TokenScanner s, StateId state, {required bool skip}) {
    final frame = s.states[state];
    if (frame == null && s.startsWith('#!')) {
      s.emitRest(TokenKind.comment);
      return StateId.root;
    }
    if (frame != null) {
      switch (frame.mode) {
        case _longString || _longComment:
          if (!_closeLong(s, frame.flags, frame.mode == _longComment)) {
            return state;
          }
        case _quoted:
          if (!_stringBody(s, frame.flags)) {
            return state;
          }
      }
    }
    var declares = false;
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      final declaring = declares;
      if (!isBlankUnit(c)) {
        declares = false;
      }
      if (isBlankUnit(c)) {
        s.emit(TokenKind.plain, s.skipBlanks());
      } else if (c == chMinus && next == chMinus) {
        final level = _longLevel(s, s.pos + 2);
        if (level >= 0) {
          s.emitLength(TokenKind.comment, 4 + level);
          if (!_closeLong(s, level, true)) {
            return s.states.state(_longComment, flags: level);
          }
        } else {
          // `---` documents, a longer run of dashes separates.
          final doc = s.peek(2) == chMinus && s.peek(3) != chMinus;
          s.emitRest(doc ? TokenKind.docComment : TokenKind.comment);
        }
      } else if (c == chOpenBracket && _longLevel(s, s.pos) >= 0) {
        final level = _longLevel(s, s.pos);
        s.emitLength(TokenKind.string, 2 + level);
        if (!_closeLong(s, level, false)) {
          return s.states.state(_longString, flags: level);
        }
      } else if (c == chDoubleQuote || c == chQuote) {
        s.emitLength(TokenKind.string, 1);
        if (!_stringBody(s, c)) {
          return s.states.state(_quoted, flags: c);
        }
      } else if (skip) {
        s.emit(
          TokenKind.plain,
          s.scanUntil4(
            chMinus,
            chOpenBracket,
            chDoubleQuote,
            chQuote,
            s.pos + 1,
          ),
        );
      } else if (isDigitUnit(c) || c == chDot && isDigitUnit(next)) {
        s.emit(TokenKind.number, _numberEnd(s));
      } else if (isIdentStartUnit(c)) {
        declares = _name(s, declaring);
      } else if (c == chColon && next == chColon) {
        final end = s.scanIdentifier(s.pos + 2);
        if (end > s.pos + 2 && s.startsWithAt('::', end)) {
          s.emit(TokenKind.constant, end + 2);
        } else {
          s.emitLength(TokenKind.punctuation, 2);
        }
      } else if ((c < 128 &&
              (asciiFlags[c] & charCOp) != 0 &&
              c != chBang &&
              c != chQuestion) ||
          c == chDot && next == chDot) {
        s.emit(TokenKind.operator, _operatorEnd(s));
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

  bool _name(TokenScanner s, bool declared) {
    final start = s.pos;
    final end = s.scanWord();
    final after = end < s.length ? s.unitAt(end) : -1;
    final member =
        s.peek(-1) == chDot || s.peek(-1) == chColon && s.peek(-2) != chColon;
    final call =
        after == chOpenParen ||
        after == chDoubleQuote ||
        after == chQuote ||
        after == chOpenBrace ||
        after == 0x20 && _callsWithBlank(s, end);
    final tag = s.lookupLastWord(_words, start, end);
    final TokenKind kind;
    if (member) {
      kind = call ? TokenKind.function : TokenKind.property;
    } else if ((tag & _kwBit) != 0) {
      kind = TokenKind.keyword;
    } else if ((tag & _constBit) != 0) {
      kind = TokenKind.constant;
    } else if (declared) {
      kind = TokenKind.function;
    } else if ((tag & _builtinBit) != 0) {
      kind = call ? TokenKind.function : TokenKind.type;
    } else if (call) {
      kind = TokenKind.function;
    } else {
      kind = TokenKind.plain;
    }
    s.emit(kind, end);
    if (!member && s.isWord(start, end, 'function')) {
      return true;
    }
    if (declared && end < s.length) {
      final u = s.unitAt(end);
      return u == chDot || u == chColon;
    }
    return false;
  }

  static bool _callsWithBlank(TokenScanner s, int from) {
    final i = s.skipBlanks(from);
    if (i >= s.length) {
      return false;
    }
    final u = s.unitAt(i);
    return u == chDoubleQuote || u == chQuote || u == chOpenBrace;
  }

  static int _numberEnd(TokenScanner s) {
    final len = s.length;
    if (s.current == 0x30 && (s.peek(1) | 0x20) == 0x78) {
      var i = s.pos + 2;
      while (i < len) {
        final u = s.unitAt(i);
        if (!isHexUnit(u) && u != chDot && u != 0x5F) {
          break;
        }
        i++;
      }
      if (i < len && (s.unitAt(i) | 0x20) == 0x70) {
        i++;
        if (i < len && (s.unitAt(i) == 0x2B || s.unitAt(i) == chMinus)) {
          i++;
        }
        i = s.scanFlags(charDigit, i);
      }
      return s.scanIdentifier(i);
    }
    return s.numberEnd();
  }

  static int _operatorEnd(TokenScanner s) {
    final c = s.current;
    final next = s.peek(1);
    if (c == chDot && next == chDot) {
      return s.peek(2) == chDot ? s.pos + 3 : s.pos + 2;
    }
    if (next == 0x3D && (c == 0x3D || c == 0x7E || c == 0x3C || c == 0x3E)) {
      return s.pos + 2;
    }
    if (c == 0x2F && next == 0x2F ||
        c == 0x3C && next == 0x3C ||
        c == 0x3E && next == 0x3E) {
      return s.pos + 2;
    }
    return s.pos + 1;
  }
}

int _longLevel(TokenScanner s, int at) {
  if (at >= s.length || s.unitAt(at) != chOpenBracket) {
    return -1;
  }
  final end = s.scanRunOf(0x3D, at + 1);
  return end < s.length &&
          s.unitAt(end) == chOpenBracket &&
          end - at - 1 <= _maxLevel
      ? end - at - 1
      : -1;
}

bool _closeLong(TokenScanner s, int level, bool comment) {
  final close = s.indexOfClosingBracket(s.pos, level);
  s.emit(
    comment ? TokenKind.comment : TokenKind.string,
    close < 0 ? s.length : close + level + 2,
  );
  return close >= 0;
}

bool _stringBody(TokenScanner s, int quote) {
  while (!s.atEnd) {
    s.emit(TokenKind.string, s.scanUntil2(quote, chBackslash));
    if (s.current == quote) {
      s.emitLength(TokenKind.string, 1);
      return true;
    }
    if (s.current == chBackslash) {
      if (s.pos + 1 >= s.length) {
        s.emitLength(TokenKind.escape, 1);
        return false;
      }
      final end = _escapeEnd(s);
      // `\z` skips blanks, so trailing ones still continue the string.
      final skips =
          s.startsWithAt('z', s.pos + 1) && s.skipBlanks(end) >= s.length;
      s.emit(TokenKind.escape, end);
      if (skips) {
        s.emitRest(TokenKind.string);
        return false;
      }
    }
  }
  return true;
}

int _escapeEnd(TokenScanner s) {
  final from = s.pos + 1;
  final len = s.length;
  final u = s.unitAt(from);
  if (u == 0x78) {
    final end = s.scanFlags(charHex, from + 1);
    return end - from > 2 ? from + 3 : end;
  }
  if (u == 0x75 && from + 1 < len && s.unitAt(from + 1) == chOpenBrace) {
    final end = s.scanFlags(charHex, from + 2);
    return end < len && s.unitAt(end) == chCloseBrace ? end + 1 : from + 1;
  }
  if (isDigitUnit(u)) {
    final end = s.scanFlags(charDigit, from);
    return end - from > 3 ? from + 3 : end;
  }
  return s.characterEnd(from);
}

const _maxLevel = 255;
